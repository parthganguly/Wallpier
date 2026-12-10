import hashlib
import json
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, Request, build_opener

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, message, headers, newurl):
        raise ValueError(f"Unexpected redirect {code}: {newurl}")

rows = [
    ("record", "https://api.wellcomecollection.org/catalogue/v2/images/y5y34jdb?include=source.contributors", "application/json", 1_500_000, True),
    ("iiif", "https://iiif.wellcomecollection.org/image/L0067157/info.json", "application/json", 1_500_000, True),
    ("original", "https://iiif.wellcomecollection.org/image/L0067157/full/full/0/default.jpg", "image/jpeg, image/png", 40*1024*1024, False),
]
for name, url, accept, cap, revalidate in rows:
    try:
        headers={"User-Agent":"Wallpier/0.2","Accept":accept}
        if revalidate:
            headers["Cache-Control"]="no-cache"
        with build_opener(NoRedirect).open(Request(url, headers=headers), timeout=22) as r:
            data=r.read(cap+1)
            if len(data)>cap:
                raise ValueError("app's byte cap")
            details = {"sample":name, "http":r.status, "bytes":len(data), "mime":r.headers.get_content_type(),
               "sha256":hashlib.sha256(data).hexdigest(), "final":r.geturl()}
            if name=="iiif":
                payload=json.loads(data)
                details.update({"id":payload.get("@id"),"width":payload.get("width"),"height":payload.get("height")})
            print(json.dumps(details), flush=True)
    except Exception as error:
        print(json.dumps({"sample":name,"error":str(error)}), flush=True)
