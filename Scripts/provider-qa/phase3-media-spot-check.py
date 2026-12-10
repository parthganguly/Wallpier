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
    markers = [tag for tag in re.findall(r"<(?:meta|img|a)\b[^>]*>", source) if name in tag]
    return dict(page=page, identity_markers=markers[:4], original=image(name, 40 * 1024 * 1024, (mime,)),
                thumbnail=image(thumbnail, 900_000, (mime,)),
                preview=image(preview, 2_000_000, (mime,)))


def butterfly():
    fields = "id,photos.id,photos.url,photos.attribution,photos.license_code,photos.hidden,photos.original_dimensions.width,photos.original_dimensions.height"
    result = json.loads(get("https://api.inaturalist.org/v2/observations?id=419415186&per_page=1&fields=" + fields, 600_000)[0])
    observation = next(item for item in result["results"] if item["id"] == 419415186)
    photo = next(item for item in observation["photos"] if item["id"] == 772939655)
    if photo["license_code"] != "cc-by" or photo["hidden"] or not photo["attribution"]:
        raise ValueError("Photo grant or attribution changed")
    square = "https://inaturalist-open-data.s3.amazonaws.com/photos/772939655/square.jpg"
    if photo["url"] != square:
        raise ValueError("Photo host or path changed")
    official = image(square.replace("square.jpg", "original.jpg"), 8_000_000, ("image/jpeg",))
    return dict(photo=photo, original=official)

tasks = {
    "inaturalist-butterfly-original": butterfly,
    "commons-saint-denis-original": lambda: image(
        "https://upload.wikimedia.org/wikipedia/commons/5/5c/Basilica_of_Saint_Denis%2C_Paris%2C_France.JPG", 8_000_000, ("image/jpeg",)
    ),
    "commons-mumbai-station-original": lambda: image(
        "https://upload.wikimedia.org/wikipedia/commons/1/1f/Mumbai%2C_India%2C_Chhatrapati_Shivaji_Maharaj_Terminus_%28Victoria_Terminus%29%2C_Railway_station.jpg",
        8_000_000, ("image/jpeg",)
    ),
}

for name, task in tasks.items():
    try:
        print(json.dumps(dict(sample=name, result=task()), ensure_ascii=False), flush=True)
    except Exception as error:
        print(json.dumps(dict(sample=name, error=str(error)), ensure_ascii=False), flush=True)
