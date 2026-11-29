import AppKit
import ImageIO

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

    var image: NSImage? { didSet { needsDisplay = true; if image != nil { placeholder = .none } } }
    var imagePixelSize: CGSize = .zero { didSet { needsDisplay = true } }
    var displayPixelSize = CGSize(width: 2880, height: 1800) { didSet { needsDisplay = true; needsLayout = true } }
    var scaling: ScalingMode = .fill { didSet { needsDisplay = true } }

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

    private func updatePlaceholder() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(startSpinner), object: nil)
        spinner.stopAnimation(nil); isShowingLoadingIndicator = false
        unavailableLabel.isHidden = placeholder != .unavailable
        setAccessibilityValue(placeholder == .unavailable ? "Preview unavailable" : nil)
        // Common modes, so the spinner still appears while the run loop tracks a drag, a live resize or a menu.
        if placeholder == .loading { perform(#selector(startSpinner), with: nil, afterDelay: Self.loadingIndicatorDelay, inModes: [.common]) }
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
        // The save control rides the desktop's own upper-right corner, so it stays put as the window resizes.
        if let accessory = cornerAccessory {
            let size = accessory.frame.size
            accessory.setFrameOrigin(NSPoint(x: stage.maxX - size.width - 10, y: stage.maxY - size.height - 10))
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

    /// The largest display-shaped rectangle that fits in `bounds`.
    static func stageRect(in bounds: CGRect, display: CGSize) -> CGRect {
        let aspect = display.width > 0 && display.height > 0 ? display.width / display.height : 1.6
        var size = CGSize(width: bounds.width, height: bounds.width / aspect)
        if size.height > bounds.height { size = CGSize(width: bounds.height * aspect, height: bounds.height) }
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height).integral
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

    var stageRect: CGRect { Self.stageRect(in: bounds.insetBy(dx: 1, dy: 1), display: displayPixelSize) }

    override func draw(_ dirtyRect: NSRect) {
        let stage = stageRect
        let outline = NSBezierPath(roundedRect: stage, xRadius: 6, yRadius: 6)
        Self.desktopColor.setFill()
        outline.fill()
        if let image {
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            NSGraphicsContext.current?.imageInterpolation = .high
            let original = imagePixelSize.width > 0 ? imagePixelSize : image.size
            let target = Self.imageRect(in: stage, image: original, display: displayPixelSize, scaling: scaling)
            image.draw(in: target, from: Self.cropRect(of: image.size, toAspectOf: target.size), operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        let scale = window?.backingScaleFactor ?? 2
        let rim = NSBezierPath(roundedRect: stage.insetBy(dx: -0.5 / scale, dy: -0.5 / scale), xRadius: 6, yRadius: 6)
        Self.rimColor.setStroke()
        rim.lineWidth = 1 / scale
        rim.stroke()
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
/// return, F toggles focus mode (Esc leaves focus mode first).
final class ViewerView: NSView {
    var onNavigate: ((Int) -> Void)?
    var onClose: (() -> Void)?
    var onToggleFocus: (() -> Void)?
    /// Esc while focus mode hides the caption and controls: returns whether it was consumed.
    var onEscape: (() -> Bool)?

    override var acceptsFirstResponder: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = Theme.stageBackdrop.cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return super.keyDown(with: event) }
        switch event.specialKey {
        case .leftArrow?, .upArrow?: onNavigate?(-1)
        case .rightArrow?, .downArrow?: onNavigate?(1)
        default:
            if event.keyCode == 53 {
                if onEscape?() != true { onClose?() }
            } else if event.charactersIgnoringModifiers == " " {
                onClose?()
            } else if event.charactersIgnoringModifiers?.lowercased() == "f", event.modifierFlags.intersection([.shift]).isEmpty {
                onToggleFocus?()
            } else {
                super.keyDown(with: event)
            }
        }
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
