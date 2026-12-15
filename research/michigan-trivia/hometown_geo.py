"""Hometown -> state code + lat/lon for the map clue, from the Census Bureau's 2023 gazetteer files
(data/raw/census: incorporated places + county subdivisions, so townships like Clinton Township resolve).
The pin is the town's center point; the letterwinner list gives a hometown, not a school address.
"""
import os, re
from functools import lru_cache

HERE = os.path.dirname(os.path.abspath(__file__))
CENSUS = os.path.join(HERE, "data", "raw", "census")

# media guide prints AP-style abbreviations (and a few typos)
STATE = {"ala": "AL", "alaska": "AK", "ariz": "AZ", "ark": "AR", "calif": "CA", "colo": "CO", "conn": "CT",
         "del": "DE", "dc": "DC", "fla": "FL", "ga": "GA", "hawaii": "HI", "idaho": "ID", "ill": "IL", "ind": "IN",
         "iowa": "IA", "kan": "KS", "ky": "KY", "la": "LA", "maine": "ME", "md": "MD", "mass": "MA", "mich": "MI",
         "mi": "MI", "minn": "MN", "miss": "MS", "mo": "MO", "mont": "MT", "neb": "NE", "nev": "NV", "nh": "NH",
         "nj": "NJ", "nm": "NM", "ny": "NY", "nc": "NC", "nd": "ND", "ohio": "OH", "okla": "OK", "ore": "OR",
         "pa": "PA", "ri": "RI", "sc": "SC", "sd": "SD", "tenn": "TN", "texas": "TX", "utah": "UT", "vt": "VT",
         "va": "VA", "wash": "WA", "wa": "WA", "wva": "WV", "wis": "WI", "wisc": "WI", "wyo": "WY"}
# foreign hometowns: (country, lat, lon) for the city named in the guide
FOREIGN = {"quebec": "Canada", "ontario": "Canada", "canada": "Canada", "rosemere": "Canada", "germany": "Germany",
           "bavaria germany": "Germany", "malaysia": "Malaysia", "france": "France", "scotland": "United Kingdom",
           "austrailia": "Australia", "australia": "Australia"}
SUFFIX = r"\s+(city|village|town|township|charter township|borough|cdp|municipality|city and borough|" \
         r"consolidated government.*|metro government.*|unified government.*|urban county|plantation|gore)$"


def key(name):
    n = name.lower().replace("ste.", "sainte").replace("st.", "saint").replace("mt.", "mount").replace("ft.", "fort")
    n = re.sub(r"\btwp\.?$", "township", n)
    return re.sub(r"[^a-z]", "", re.sub(r"\(.*?\)", "", n))


def gaz_names(name):
    """Census NAME -> the spellings a person would write: 'Traverse City city' -> 'Traverse City',
    'Nashville-Davidson metropolitan government (balance)' -> 'Nashville', 'Urban Honolulu CDP' -> 'Honolulu'."""
    base = re.sub(r"\s*\(.*?\)", "", name)
    base = re.sub(r"\s+(city|village|town|borough|CDP|municipality|city and borough|urban county|"
                  r"metropolitan government|consolidated government|unified government|plantation|gore)$", "", base)
    out = [base]
    if base.endswith(" township"):
        out.append(re.sub(r"\s+(charter\s+)?township$", "", base) + " township")
    if "-" in base:
        out.append(base.split("-")[0])
    for pre in ("Urban ", "The Village of ", "Village of ", "City of "):
        if base.startswith(pre):
            out.append(base[len(pre):])
    return out


@lru_cache(None)
def gazetteer():
    idx = {}
    # places first, so a city wins over a same-named township; within a file the largest town wins
    for fname in ("2023_Gaz_place_national.txt", "2023_Gaz_cousubs_national.txt"):
        rows = open(os.path.join(CENSUS, fname), encoding="latin-1").read().splitlines()
        head = [h.strip() for h in rows[0].split("\t")]
        found = {}
        for line in rows[1:]:
            f = dict(zip(head, (c.strip() for c in line.split("\t"))))
            for n in gaz_names(f["NAME"]):
                k = (f["USPS"], key(n))
                # a charter township is the populous suburb (Clinton, Shelby, Washington in Macomb County)
                rank = ("charter township" in f["NAME"], float(f["ALAND"] or 0))
                if k not in idx and (k not in found or rank > found[k][2]):
                    found[k] = (float(f["INTPTLAT"]), float(f["INTPTLONG"]), rank)
        idx.update(found)
    return idx


# the guide's misspellings and neighborhood names -> the Census town
CITY_FIX = {"dearbor": "Dearborn", "worchester": "Worcester", "metaire": "Metairie", "losa angeles": "Los Angeles",
            "lon beach": "Long Beach", "pickney": "Pinckney", "norfalk": "Norfolk", "santa yuez": "Santa Ynez",
            "east orance": "East Orange", "north olmstead": "North Olmsted", "grosse point": "Grosse Pointe",
            "camarilla": "Camarillo", "coral spring": "Coral Springs", "silver springs": "Silver Spring",
            "patterson": "Paterson", "harford": "Hartford", "planton": "Plantation", 
            "saint claire shores": "St. Clair Shores", "orchard lake": "Orchard Lake Village", "harland": "Hartland", "grosse": "Grosse Ile",
            ("CT", "newton"): "Newtown", ("FL", "deerfield"): "Deerfield Beach", ("MI", "grosse pointe"): "Grosse Pointe",
            ("MI", "clinton township"): "Clinton township", ("MI", "macomb"): "Macomb township",
            ("MI", "canton"): "Canton township", ("MI", "shelby"): "Shelby township"}
# neighborhoods / unincorporated communities / foreign cities the gazetteer has no entry for
PIN = {"blacklick": (39.99, -82.81), "alto": (42.85, -85.38), "davisburg": (42.75, -83.54),
       "union lake": (42.61, -83.45), "new boston": (42.16, -83.40), "ellenwood": (33.62, -84.26),
       "byfield": (42.75, -70.94), "wexford": (40.63, -80.06), "north hills": (40.55, -80.03),
       "lake braddock": (38.80, -77.27), "greenwell springs": (30.53, -90.99), "klein": (30.03, -95.52),
       "cypress": (29.97, -95.69), "cardiff": (33.02, -117.28), "kingwood": (30.05, -95.19), "alief": (29.71, -95.59),
       "dorchester": (42.30, -71.07), "roxbury": (42.33, -71.09), "west roxbury": (42.28, -71.16),
       "encino": (34.16, -118.50), "pacoima": (34.26, -118.41), "chatsworth": (34.26, -118.60),
       "canyon country": (34.42, -118.47), "prairie view": (42.19, -87.94), "del valle": (30.17, -97.61),
       "maui": (20.89, -156.47), "south orange": (40.75, -74.26), "summer field": (28.99, -82.03), "ponte vedra beach": (30.24, -81.39),
       "montreal": (45.50, -73.57), "longueuil": (45.53, -73.52), "fabreville": (45.57, -73.79),
       "rosemere": (45.64, -73.80), "etobicoke": (43.62, -79.51), "toronto": (43.65, -79.38),
       "windsor": (42.31, -83.04), "ottawa": (45.42, -75.70), "frankfurt": (50.11, 8.68), "cologne": (50.94, 6.96),
       "miesbach": (47.79, 11.83), "kuala lampur": (3.14, 101.69), "bordeaux": (44.84, -0.58),
       "aberdeen": (57.15, -2.09), "melbourne": (-37.81, 144.96)}


def locate(city, state):
    """(state_code, country, lat, lon); lat/lon None when the town cannot be placed."""
    city, state = (city or "").strip(), (state or "").strip()
    m = re.match(r"^(.+?),\s*(\S+)$", state)                # "Grosse" / "Ile, Mich." split in the guide
    if m and m.group(2).lower().strip(".") in STATE:
        city, state = f"{city} {m.group(1)}", m.group(2)
    city = re.sub(r"^#\d+:\s*", "", city)                    # "#33: Harland" (jersey glued on)
    s = re.sub(r"[^a-z ]", "", state.lower()).strip()
    if s in FOREIGN:
        c = city.lower() if city.lower() in PIN else s     # "Quebec" / "Rosemere" printed swapped
        lat, lon = PIN.get(c, (None, None))
        return None, FOREIGN[s], lat, lon
    code = STATE.get(s.replace(" ", ""))
    if not code:
        return None, None, None, None
    c = CITY_FIX.get((code, city.lower())) or CITY_FIX.get(city.lower()) or city
    g = gazetteer()
    wants_twp = bool(re.search(r"township|twp", c, re.I))
    cands = [key(c), key(c) + "township"] if not wants_twp else [key(re.sub(r"\s*(township|twp\.?)", "", c, flags=re.I)) + "township", key(c)]
    for k in cands:
        if (code, k) in g:
            return code, "USA", g[(code, k)][0], g[(code, k)][1]
    if city.lower() in PIN:
        return code, "USA", *PIN[city.lower()]
    return code, "USA", None, None


def clean_city(city, state):
    """The town's corrected display name ('East Orance' -> 'East Orange'); unknown towns pass through."""
    city, state = (city or "").strip(), (state or "").strip()
    m = re.match(r"^(.+?),\s*(\S+)$", state)
    if m and m.group(2).lower().strip(".") in STATE:
        city = f"{city} {m.group(1)}"
    city = re.sub(r"^#\d+:\s*", "", city)
    code = STATE.get(re.sub(r"[^a-z]", "", state.lower()))
    fixed = CITY_FIX.get((code, city.lower())) or CITY_FIX.get(city.lower())
    return re.sub(r"\s+township$", " Township", fixed) if fixed else city or None
