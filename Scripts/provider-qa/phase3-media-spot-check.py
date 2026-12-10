import hashlib
import html
import io
import json
import re
from urllib.parse import urlparse
from urllib.request import HTTPRedirectHandler, Request, build_opener

from PIL import Image

def get(url, limit):
    class SameHost(HTTPRedirectHandler):
        def redirect_request(self, request, fp, code, message, headers, newurl):
            new = urlparse(newurl)
            if new.scheme != "https" or new.hostname != urlparse(url).hostname:
                raise ValueError("Unexpected redirect: " + newurl)
            return super().redirect_request(request, fp, code, message, headers, newurl)

    request = Request(url, headers={"User-Agent": "Wallpier/1.0 (bounded publisher media verification)"})
    with build_opener(SameHost).open(request, timeout=20) as reply:
        if int(reply.headers.get("Content-Length", "0")) > limit:
            raise ValueError("Over byte limit")
        data = reply.read(limit + 1)
        if len(data) > limit:
            raise ValueError("Over byte limit")
        return data, reply.headers.get_content_type(), reply.geturl()

def image(url, limit, allowed):
    data, mime, final = get(url, limit)
    if mime not in allowed or final != url:
        raise ValueError(f"Unexpected response: {mime} {final}")
    with Image.open(io.BytesIO(data)) as source:
        if getattr(source, "n_frames", 1) != 1 or source.width * source.height > 54_000_000:
            raise ValueError("Unexpected frame count or pixel count")
        size = f"{source.format} {source.width} {source.height}"
        source.verify()
    with Image.open(io.BytesIO(data)) as source:
        source.load()

    return dict(url=url, mime=mime, bytes=len(data), image=size, sha256=hashlib.sha256(data).hexdigest())

def wellcome():
    record = json.loads(get("https://api.wellcomecollection.org/catalogue/v2/images/y5y34jdb?include=source.contributors", 350_000)[0])
    base = "https://iiif.wellcomecollection.org/image/L0067157"
    locations = [x for x in record["locations"] if x["url"] == base + "/info.json"]
    if record["id"] != "y5y34jdb" or len(locations) != 1:
        raise ValueError("Record or image identifier mismatch")
    loc = locations[0]
    if loc["license"]["id"] != "cc-by" or not loc["credit"] or any(
        x["status"]["id"] != "open" for x in loc["accessConditions"]
    ) or loc["license"]["url"].rstrip("/") not in (
        "https://creativecommons.org/licenses/by/4.0", "http://creativecommons.org/licenses/by/4.0"
    ):
        raise ValueError("Attribution, licence or access conditions changed")
    info = json.loads(get(base + "/info.json", 128_000)[0])
    if info.get("@id") != base or (info["width"], info["height"]) != (7107, 6077):
        raise ValueError("IIIF identity or size changed")
    details = image(base + "/full/full/0/default.jpg", 40 * 1024 * 1024, ("image/jpeg",))
    if details["image"] != "JPEG 7107 6077":
        raise ValueError("Full-size rendition changed")
    return dict(credit=loc["credit"], deed=loc["license"]["url"], **details)

def pepper(stem):
    root = "https://www.peppercarrot.com"
    name = stem + "_by-David-Revoy"
    page = f"{root}/en/viewer/wallpapers-src__{name}.html"
    source = get(page, 128_000)[0].decode()
    original = f"{root}/0_sources/0ther/wallpapers/hi-res/{name}.jpg"
    preview = f"{root}/0_sources/0ther/wallpapers/low-res/{name}.jpg"
    footer = source.split('<div class="ViewFooterInfo">', 1)[1].split("</div>", 1)[0]
    if not all(needle in source for needle in (
        f'href="{original}"', f'src="{preview}"', "Attribution to <strong>David Revoy</strong>"
    )) or not all(needle in footer for needle in (
        "by David Revoy", 'href="https://creativecommons.org/licenses/by/4.0/deed.en">CC-BY 4.0</a>'
    )):
        raise ValueError("Missing exact page grant or links")
    return dict(page=page, original=image(original, 40*1024*1024, ("image/jpeg",)),
                preview=image(preview, 2_000_000, ("image/jpeg",)))

def morevna(page, name, thumbnail, preview, mime="image/png"):
    source = get(page, 900_000)[0].decode()
    if "Artwork by Anastasia Majzhegisheva (Morevna Project)" not in source or "Creative Commons Attribution 4.0" not in source:
        raise ValueError("Missing work-specific licence or credit")
    urls = sorted(set(re.findall(
        r'https://morevnaproject\.org/wp-content/uploads/(?:2017|2018)/[^"<> ,]+?\.(?:png|jpe?g)', html.unescape(source)
    )))
    files = (name, thumbnail, preview)
    if any(url not in urls for url in files):
        raise ValueError("Missing one of the three per-work publisher URLs")
    return dict(page=page, original=image(name, 40 * 1024 * 1024, (mime,)),
                thumbnail=image(thumbnail, 900_000, (mime,)),
                preview=image(preview, 2_000_000, (mime,)))


tasks = {
    "morevna-two-souls-original": lambda: image(
        "https://morevnaproject.org/wp-content/uploads/2021/02/02-03-m.jpg", 1_000_000, ("image/jpeg",)
    ),
    "wellcome-botanical-original": wellcome,
    "pepper-temple-of-ah": lambda: pepper("2021-12-15_Episode-36-The-temple-of-Ah"),
    "pepper-episode-30": lambda: pepper("2019-07-20_Episode-30-page-1"),
    "morevna-sorry": lambda: morevna("https://morevnaproject.org/2017/07/19/new-artwork-sorry/", "https://morevnaproject.org/wp-content/uploads/2017/07/2017-07-13-1.png", "https://morevnaproject.org/wp-content/uploads/2017/07/2017-07-13-1-300x200.png", "https://morevnaproject.org/wp-content/uploads/2017/07/2017-07-13-1-1024x683.png"),
    "morevna-eleanora": lambda: morevna("https://morevnaproject.org/2018/02/04/new-artwork-eleanora-2/", "https://morevnaproject.org/wp-content/uploads/2018/02/2018-02-03-ele.png", "https://morevnaproject.org/wp-content/uploads/2018/02/2018-02-03-ele-300x266.png", "https://morevnaproject.org/wp-content/uploads/2018/02/2018-02-03-ele-1024x908.png"),
}
for name, task in tasks.items():
    try:
        print(json.dumps(dict(sample=name, result=task()), ensure_ascii=False), flush=True)
    except Exception as error:
        print(json.dumps(dict(sample=name, error=str(error)), ensure_ascii=False), flush=True)
