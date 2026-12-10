import hashlib
import json
import re
from urllib.parse import urlencode
from urllib.request import Request, urlopen

def get(base, query=None, limit=1_500_000):
    url=base+("?" + urlencode(query) if query else "")
    req=Request(url, headers={"User-Agent":"Wallpier/0.2 (https://github.com/parthganguly/Wallpier)","Accept":"*/*"})
    with urlopen(req, timeout=14) as reply:
        content=reply.read(limit+1)
        if len(content)>limit: raise ValueError("Exceeded byte bound")
        return content, reply.geturl()

def commons():
    body,url=get("https://commons.wikimedia.org/w/api.php", {"action":"query","format":"json","formatversion":"2","pageids":"46727937|106022529","prop":"imageinfo","iiprop":"url|mime|size|sha1|extmetadata","iiextmetadatafilter":"License|LicenseUrl|Artist|Attribution|AttributionRequired|ObjectName|Credit|Restrictions"})
    return json.loads(body)

def inat():
    body,final=get("https://www.inaturalist.org/photos/772939655",limit=2_000_000)
    html=body.decode()
    licences=sorted(set(re.findall(r'https?://creativecommons\.org/(?:licenses|publicdomain)/[a-z-]+/[0-9.]+/?',html)))
    return {"final":final,"licences":licences,"identity": "772939655" in html,"credit":"Riyan Konkath" in html}

def nasa(query, center=None):
    params={"q":query,"media_type":"image","page_size":20,"page":1}
    if center: params["center"]=center
    body,_=get("https://images-api.nasa.gov/search",params)
    items=json.loads(body)["collection"]["items"]
    rows=[]
    for item in items:
        data=item["data"][0]
        keys=["nasa_id","center","title","photographer","secondary_creator","description","keywords"]
        d={k:data.get(k) for k in keys}
        d["links"]=item.get("links")
        rows.append(d)
    return rows

samples={"commons":commons,"inat-photo-page":inat, "nasa-orion":lambda:nasa("Orion"),"nasa-moon":lambda:nasa("Moon"),"nasa-earth-horizon":lambda:nasa("Earth horizon","JSC"),"nasa-hubble":lambda:nasa("Hubble galaxy")}
for name,task in samples.items():
    try: print(json.dumps({"sample":name,"value":task()},ensure_ascii=False),flush=True)
    except Exception as e: print(json.dumps({"sample":name,"error":str(e)}),flush=True)
