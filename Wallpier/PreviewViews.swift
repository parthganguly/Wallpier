import AppKit
import ImageIO

/// Truthful framing metrics computed only from known, uncropped preview data.
/// Returns `nil` when no uncropped framing is available (no image, a cropped thumbnail,
/// or `Center` mode without known original pixel dimensions).
struct CropProofingMetrics: Equatable {
    let scaling: ScalingMode
    let visibleWidthFraction: CGFloat
    let visibleHeightFraction: CGFloat
    let croppedAreaFraction: CGFloat
    let cropsHorizontally: Bool
    let cropsVertically: Bool

    var isCropped: Bool { croppedAreaFraction >= 0.005 }
    var croppedPercent: Int { Int((croppedAreaFraction * 100).rounded()) }
    var visibleWidthPercent: Int { Int((visibleWidthFraction * 100).rounded()) }
    var visibleHeightPercent: Int { Int((visibleHeightFraction * 100).rounded()) }

    /// Concise caption copy describing exactly how much of the artwork lands on screen.
    var summary: String {
        guard isCropped else {
            switch scaling {
            case .fit: return "Fit shows 100% of artwork"
            case .fill: return "Fill matches display aspect · 0% cropped"
            case .center: return "Center shows 100% of artwork"
            }
        }
        let mode = scaling.displayName
        if (cropsHorizontally && visibleWidthPercent == 100) || (cropsVertically && visibleHeightPercent == 100) {
            return "\(mode) crops \(croppedPercent)% of artwork"
        }
        if cropsHorizontally && cropsVertically {
            return "\(mode) shows \(visibleWidthPercent)% × \(visibleHeightPercent)% · \(croppedPercent)% cropped"
        }
        if cropsHorizontally {
            return "\(mode) shows \(visibleWidthPercent)% of width · \(croppedPercent)% cropped"
        }
        return "\(mode) shows \(visibleHeightPercent)% of height · \(croppedPercent)% cropped"
    }

    static func compute(
        imagePixelSize: CGSize,
        previewImageSize: CGSize = .zero,
        displayPixelSize: CGSize,
        scaling: ScalingMode,
        fidelity: PreviewFidelity
    ) -> CropProofingMetrics? {
        guard fidelity >= .lowResolution,
              displayPixelSize.width > 0, displayPixelSize.height > 0 else { return nil }
        let hasKnownOriginalSize = imagePixelSize.width > 0 && imagePixelSize.height > 0
        // Center maps 1:1 original pixels to display pixels; without known original pixel dimensions,
        // a downsampled preview cannot truthfully report how much Center crops.
        if scaling == .center && !hasKnownOriginalSize { return nil }
        let effectiveSize = hasKnownOriginalSize ? imagePixelSize : previewImageSize
        return compute(fullImageSize: effectiveSize, displayPixelSize: displayPixelSize, scaling: scaling)
    }

    /// Pure sizing for a known full image. Preview callers first verify their bitmap's fidelity;
    /// catalogue callers can instead use the provider's verified original dimensions.
    static func compute(fullImageSize effectiveSize: CGSize, displayPixelSize: CGSize,
                        scaling: ScalingMode) -> CropProofingMetrics? {
        guard effectiveSize.width.isFinite, effectiveSize.height.isFinite,
              displayPixelSize.width.isFinite, displayPixelSize.height.isFinite,
              effectiveSize.width > 0, effectiveSize.height > 0,
              displayPixelSize.width > 0, displayPixelSize.height > 0 else { return nil }
        let visibleW: CGFloat
        let visibleH: CGFloat
        switch scaling {
        case .fit:
            visibleW = 1
            visibleH = 1
        case .fill:
            let scale = max(displayPixelSize.width / effectiveSize.width,
                            displayPixelSize.height / effectiveSize.height)
            let scaledW = effectiveSize.width * scale
            let scaledH = effectiveSize.height * scale
            visibleW = min(1, displayPixelSize.width / scaledW)
            visibleH = min(1, displayPixelSize.height / scaledH)
        case .center:
            visibleW = min(1, displayPixelSize.width / effectiveSize.width)
            visibleH = min(1, displayPixelSize.height / effectiveSize.height)
        }
        let croppedArea = max(0, 1 - visibleW * visibleH)
        return CropProofingMetrics(
            scaling: scaling,
            visibleWidthFraction: visibleW,
            visibleHeightFraction: visibleH,
            croppedAreaFraction: croppedArea,
            cropsHorizontally: visibleW < 1,
            cropsVertically: visibleH < 1
        )
    }
}

/// Estimates how the desktop will show a wallpaper: inside a frame with the target display's
/// proportions, scaled by the chosen mode. The image may be a downsampled preview, so
/// geometry always comes from the original's pixel size, never the preview bitmap's; the
/// preview must therefore hold the whole original (see `WallpaperReference.remotePreview`).
final class DesktopPreviewView: NSView {
    static let desktopColor = Theme.desktopMat
    /// The display's edge, which shows how much of the screen Fit and Center leave empty. In dark
    /// appearances the desktop fill is within 1.1:1 of the backdrop, so the rim alone carries the
    /// boundary: a neutral mid-gray hairline at ≥ 3:1 against both. In light the dark fill already does.
    static let rimColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.42) : NSColor(white: 0, alpha: 0.16)
    }

    var image: NSImage? {
        didSet {
            needsDisplay = true
            if showsCropBleed { needsLayout = true }
            if image != nil { placeholder = .none }
            updateAccessibleMediaState()
        }
    }
    var imagePixelSize: CGSize = .zero {
        didSet {
            needsDisplay = true
            if showsCropBleed { needsLayout = true }
        }
    }
    var displayPixelSize = CGSize(width: 2880, height: 1800) { didSet { needsDisplay = true; needsLayout = true } }
    /// The target display's reported desktop fill color, if macOS exposes one; `nil` falls back
    /// to the approximate Print Room neutral mat (`desktopColor`).
    var reportedDesktopFillColor: NSColor? {
        didSet {
            if reportedDesktopFillColor != oldValue {
                needsDisplay = true
                updatePlaceholderAppearance()
            }
        }
    }
    /// The fill color drawn behind Fit and Center margins on the stage.
    var effectiveDesktopColor: NSColor {
        reportedDesktopFillColor ?? Self.desktopColor
    }
    var scaling: ScalingMode = .fill {
        didSet {
            needsDisplay = true
            if showsCropBleed { needsLayout = true }
        }
    }
    /// Tracks how faithfully the stage's bitmap represents the full original; cropped thumbnails never draw crop bleed.
    var previewFidelity: PreviewFidelity = .original {
        didSet {
            if previewFidelity != oldValue {
                needsDisplay = true
                needsLayout = true
            }
        }
    }
    /// When true and the current scaling crops known uncropped artwork, reveals the clipped outer bleed around the display rim.
    var showsCropBleed = false {
        didSet {
            if showsCropBleed != oldValue {
                needsDisplay = true
                needsLayout = true
            }
        }
    }

    var activeCropMetrics: CropProofingMetrics? {
        guard let image else { return nil }
        return CropProofingMetrics.compute(
            imagePixelSize: imagePixelSize,
            previewImageSize: image.size,
            displayPixelSize: displayPixelSize,
            scaling: scaling,
            fidelity: previewFidelity
        )
    }

    var isDrawingCropBleed: Bool {
        showsCropBleed && image != nil && (activeCropMetrics?.isCropped == true)
    }

    /// What the empty stage says while it has no picture. Never a substitute image: a spinner once loading
    /// has taken a moment (cached pictures arrive first, so browsing them never flickers), or a note that
    /// the preview couldn't be loaded, so an empty display isn't mistaken for a dark wallpaper.
    enum Placeholder { case none, loading, unavailable }
    static let loadingIndicatorDelay: TimeInterval = 0.2
    var placeholder: Placeholder = .none { didSet { if placeholder != oldValue { updatePlaceholder() } } }
    private let spinner = NSProgressIndicator()
    private let unavailableLabel = NSTextField(labelWithString: "Preview Unavailable")

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityIdentifier("wallpier-desktop-preview")
        updateAccessibleMediaState()
        // Both sit on the desktop fill, which is dark in either appearance.
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.appearance = NSAppearance(named: .darkAqua)
        unavailableLabel.appearance = NSAppearance(named: .darkAqua)
        unavailableLabel.textColor = .secondaryLabelColor
        unavailableLabel.isHidden = true
        addSubview(spinner)
        addSubview(unavailableLabel)
    }

    private(set) var isShowingLoadingIndicator = false

    private func updatePlaceholderAppearance() {
        let isLightFill: Bool
        if let srgb = reportedDesktopFillColor?.usingColorSpace(.sRGB) {
            let luminance = 0.2126 * srgb.redComponent + 0.7152 * srgb.greenComponent + 0.0722 * srgb.blueComponent
            isLightFill = luminance > 0.55
        } else {
            isLightFill = false
        }
        let appearance = NSAppearance(named: isLightFill ? .aqua : .darkAqua)
        spinner.appearance = appearance
        unavailableLabel.appearance = appearance
    }

    private func updatePlaceholder() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(startSpinner), object: nil)
        spinner.stopAnimation(nil); isShowingLoadingIndicator = false
        unavailableLabel.isHidden = placeholder != .unavailable
        updateAccessibleMediaState()
        // Common modes, so the spinner still appears while the run loop tracks a drag, a live resize or a menu.
        if placeholder == .loading { perform(#selector(startSpinner), with: nil, afterDelay: Self.loadingIndicatorDelay, inModes: [.common]) }
    }

    private func updateAccessibleMediaState() {
        if let pixels = image?.representations.first {
            setAccessibilityValue("Preview loaded, \(pixels.pixelsWide) by \(pixels.pixelsHigh) pixels")
        }
        else if placeholder == .unavailable { setAccessibilityValue("Preview unavailable") }
        else { setAccessibilityValue("Preview pending") }
    }

    @objc private func startSpinner() {
        guard placeholder == .loading else { return }
        spinner.startAnimation(nil); isShowingLoadingIndicator = true
    }

    override func layout() {
        super.layout()
        let stage = stageRect
        spinner.sizeToFit()
        spinner.setFrameOrigin(NSPoint(x: stage.midX - spinner.frame.width / 2, y: stage.midY - spinner.frame.height / 2))
        unavailableLabel.sizeToFit()
        unavailableLabel.setFrameOrigin(NSPoint(x: (stage.midX - unavailableLabel.frame.width / 2).rounded(),
                                                y: (stage.midY - unavailableLabel.frame.height / 2).rounded()))
        // Keep Save accessible in Focus mode without covering a small crop viewport.
        if let accessory = cornerAccessory {
            let size = accessory.frame.size
            let fitsStage = stage.width >= size.width + 20 && stage.height >= size.height + 20
            let anchor = isDrawingCropBleed && !fitsStage ? bounds : stage
            accessory.setFrameOrigin(NSPoint(x: anchor.maxX - size.width - 10, y: anchor.maxY - size.height - 10))
        }
    }

    /// A control drawn over the stage's upper-right corner, above the picture.
    var cornerAccessory: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let cornerAccessory { addSubview(cornerAccessory) }
            needsLayout = true
        }
    }

    required init?(coder: NSCoder) { fatalError("Use programmatic initialization") }

    /// The largest display-shaped rectangle that fits in `bounds`, with optional initial room for bleed.
    static func stageRect(in bounds: CGRect, display: CGSize, bleedHorizontally: Bool = false, bleedVertically: Bool = false) -> CGRect {
        func fit(in rect: CGRect) -> CGRect {
            let aspect = display.width > 0 && display.height > 0 ? display.width / display.height : 1.6
            var size = CGSize(width: rect.width, height: rect.width / aspect)
            if size.height > rect.height { size = CGSize(width: rect.height * aspect, height: rect.height) }
            return CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                          width: size.width, height: size.height).integral
        }
        let base = fit(in: bounds)
        guard bleedHorizontally || bleedVertically else { return base }
        let dx = bleedHorizontally ? floor(bounds.width * 0.16) : 0
        let dy = bleedVertically ? floor(bounds.height * 0.16) : 0
        let inset = bounds.insetBy(dx: dx, dy: dy)
        guard inset.width > 40, inset.height > 40 else { return base }
        let candidate = fit(in: inset)
        if candidate.width < base.width * 0.64 || candidate.height < base.height * 0.64 {
            let fallback = bounds.insetBy(
                dx: bleedHorizontally ? floor(bounds.width * 0.12) : 0,
                dy: bleedVertically ? floor(bounds.height * 0.12) : 0
            )
            return fallback.width > 40 && fallback.height > 40 ? fit(in: fallback) : base
        }
        return candidate
    }

    /// Where the full original lands inside `stage` for a scaling mode (may extend past it for Fill/Center).
    static func imageRect(in stage: CGRect, image: CGSize, display: CGSize, scaling: ScalingMode) -> CGRect {
        guard image.width > 0, image.height > 0, stage.width > 0 else { return stage }
        let size: CGSize
        switch scaling {
        case .fill, .fit:
            let ratios = (stage.width / image.width, stage.height / image.height)
            let scale = scaling == .fill ? max(ratios.0, ratios.1) : min(ratios.0, ratios.1)
            size = CGSize(width: image.width * scale, height: image.height * scale)
        case .center:
            let scale = display.width > 0 ? stage.width / display.width : 1
            size = CGSize(width: image.width * scale, height: image.height * scale)
        }
        return CGRect(x: stage.midX - size.width / 2, y: stage.midY - size.height / 2, width: size.width, height: size.height)
    }

    var stageRect: CGRect {
        let metrics = isDrawingCropBleed ? activeCropMetrics : nil
        let initialStage = Self.stageRect(
            in: bounds.insetBy(dx: 1, dy: 1),
            display: displayPixelSize,
            bleedHorizontally: metrics?.cropsHorizontally ?? false,
            bleedVertically: metrics?.cropsVertically ?? false
        )
        guard metrics != nil, let image else { return initialStage }
        let available = bounds.insetBy(dx: 4, dy: 4)
        guard !available.isEmpty else { return initialStage }

        // Pixel-aligned stage bounds can round width and height differently. In a proof, keep
        // the display's aspect exact so the artwork intersection agrees with the crop metrics.
        let aspect = displayPixelSize.width / displayPixelSize.height
        let height = min(initialStage.height, initialStage.width / aspect)
        let width = height * aspect
        let stage = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)

        // Fit the complete proof into the view. Both rectangles use the same scale so the area
        // outside the frame always represents the entire crop, even on extreme panoramas.
        let artwork = imageRect(in: stage, for: image)
        let scale = min(1, available.width / artwork.width, available.height / artwork.height)
        let size = CGSize(width: stage.width * scale, height: stage.height * scale)
        return CGRect(x: stage.midX - size.width / 2, y: stage.midY - size.height / 2, width: size.width, height: size.height)
    }

    private func imageRect(in stage: CGRect, for image: NSImage) -> CGRect {
        let original = imagePixelSize.width > 0 && imagePixelSize.height > 0 ? imagePixelSize : image.size
        return Self.imageRect(in: stage, image: original, display: displayPixelSize, scaling: scaling)
    }

    override func draw(_ dirtyRect: NSRect) {
        let stage = stageRect
        let scale = window?.backingScaleFactor ?? 2
        let drawBleed = isDrawingCropBleed
        let cornerRadius = max(0, min(6, stage.width / 2, stage.height / 2))
        let outline = NSBezierPath(roundedRect: stage, xRadius: cornerRadius, yRadius: cornerRadius)

        if let image, drawBleed {
            let target = imageRect(in: stage, for: image)
            let source = Self.cropRect(of: image.size, toAspectOf: target.size)
            if !target.isEmpty {
                let bleedRadius = min(4, target.width / 2, target.height / 2)
                let bleedPath = NSBezierPath(roundedRect: target, xRadius: bleedRadius, yRadius: bleedRadius)
                let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                NSGraphicsContext.saveGraphicsState()
                bleedPath.addClip()
                NSGraphicsContext.current?.imageInterpolation = .high
                image.draw(in: target, from: source, operation: .sourceOver, fraction: highContrast ? 0.36 : 0.28)
                NSGraphicsContext.restoreGraphicsState()
                Theme.hairlineColor.setStroke()
                bleedPath.lineWidth = 1 / scale
                bleedPath.stroke()
            }
        }

        effectiveDesktopColor.setFill()
        outline.fill()
        if let image {
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            NSGraphicsContext.current?.imageInterpolation = .high
            let target = imageRect(in: stage, for: image)
            image.draw(in: target, from: Self.cropRect(of: image.size, toAspectOf: target.size), operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }

        if drawBleed {
            let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let lineWidth: CGFloat = highContrast ? 2 : 1.5
            let frame = NSBezierPath(roundedRect: stage.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2),
                                     xRadius: cornerRadius, yRadius: cornerRadius)
            Theme.accentText.setStroke()
            frame.lineWidth = lineWidth
            frame.stroke()
        } else {
            let rim = NSBezierPath(roundedRect: stage.insetBy(dx: -0.5 / scale, dy: -0.5 / scale), xRadius: 6, yRadius: 6)
            Self.rimColor.setStroke()
            rim.lineWidth = 1 / scale
            rim.stroke()
        }
    }

    /// Trims a preview's rounding difference from the original's shape. A thumbnail that was cropped
    /// (Wallhaven's 16:9 `thumbs.large` of another shape) can't be restored this way; it is labelled instead.
    static func cropRect(of size: CGSize, toAspectOf target: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, target.width > 0, target.height > 0 else { return CGRect(origin: .zero, size: size) }
        let aspect = target.width / target.height
        if size.width / size.height > aspect {
            let width = size.height * aspect
            return CGRect(x: (size.width - width) / 2, y: 0, width: width, height: size.height)
        }
        let height = size.width / aspect
        return CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
    }

    /// Reads only the image header; call off the main thread.
    nonisolated static func pixelSize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}

/// Container for the single-wallpaper preview, on the studio mat. Owns its keyboard: ←/→ browse, Space or Esc
/// return, F toggles focus mode (Esc leaves focus mode first), S cycles scaling, B or holding ⌥ proofs crops.
final class ViewerView: NSView {
    var onNavigate: ((Int) -> Void)?
    var onClose: (() -> Void)?
    var onToggleFocus: (() -> Void)?
    var onCycleScaling: (() -> Void)?
    var onToggleCropBleed: (() -> Void)?
    var onPeekCropBleed: ((Bool) -> Void)?
    /// Esc while focus mode hides the caption and controls: returns whether it was consumed.
    var onEscape: (() -> Bool)?
    private var isPeekingCropBleed = false

    override var acceptsFirstResponder: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = Theme.stageBackdrop.cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private func setPeekingCropBleed(_ peeking: Bool) {
        guard peeking != isPeekingCropBleed else { return }
        isPeekingCropBleed = peeking
        onPeekCropBleed?(peeking)
    }

    override func keyDown(with event: NSEvent) {
        if isPeekingCropBleed { setPeekingCropBleed(false) }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return super.keyDown(with: event) }
        switch event.specialKey {
        case .leftArrow?, .upArrow?: onNavigate?(-1)
        case .rightArrow?, .downArrow?: onNavigate?(1)
        default:
            if event.keyCode == 53 {
                if onEscape?() != true { onClose?() }
            } else if event.charactersIgnoringModifiers == " " {
                onClose?()
            } else if event.modifierFlags.intersection([.shift]).isEmpty,
                      let key = event.charactersIgnoringModifiers?.lowercased() {
                switch key {
                case "f": onToggleFocus?()
                case "s": onCycleScaling?()
                case "b": onToggleCropBleed?()
                default: super.keyDown(with: event)
                }
            } else {
                super.keyDown(with: event)
            }
        }
    }

    override func flagsChanged(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        setPeekingCropBleed(modifiers == .option)
        super.flagsChanged(with: event)
    }

    override func resignFirstResponder() -> Bool {
        setPeekingCropBleed(false)
        return super.resignFirstResponder()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("Use programmatic initialization") }

    override func cancelOperation(_ sender: Any?) { if onEscape?() != true { onClose?() } }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { onClose?() }
    }
}
