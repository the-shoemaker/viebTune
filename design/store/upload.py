#!/usr/bin/env python3
"""Puts listing.json and the pictures of build.py on App Store Connect. Only for the owner: needs the apple-release skill.

  design/store/upload.py texts       version, texts, categories, age rating, review notes
  design/store/upload.py price       free, in every country except mainland China
  design/store/upload.py pictures    screenshots, header and search picture (replaces the ones that are there)
  design/store/upload.py build       attaches the newest build that Apple has processed
  design/store/upload.py check       shows what's there. Changes nothing

Nothing in here sends the app to review or releases it.
"""
import concurrent.futures, json, os, pathlib, re, subprocess, sys, time, urllib.request

HERE = pathlib.Path(__file__).resolve().parent
STORE = pathlib.Path("~/Library/Caches/viebTune-build/store").expanduser()
TOOL = os.path.expanduser("~/.claude/skills/apple-release/scripts/apple-release")
LISTING = json.loads((HERE / "listing.json").read_text())
VERSION = re.search(r'Release\(version: "([^"]+)"', (HERE / "../../Sources/viebTune/App/Releases.swift").read_text())[1]
# Folder of build.py -> group in Apple's asset library. Both displays of the iPhone Duo share one, with room for ten.
GROUPS = {"IPHONE_DYNAMIC_ISLAND_LARGE_PROFILE": [("phone", 10)], "IPAD_13_PROFILE": [("pad", 10)],
          "IPHONE_DUO_PROFILE": [("duo-open", 6), ("duo", 4)]}


def api(method, path, body=None, allowed=()):
    """One call. The key stays on the release Mac, the tool passes the call on."""
    for attempt in range(4):
        run = subprocess.run([TOOL, "api", method, path] + (["-"] if body else []), capture_output=True, text=True,
                             input=json.dumps(body) if body else None)
        answer = json.loads(run.stdout) if run.stdout.strip() else {}
        if run.returncode == 0 and "errors" not in answer:
            return answer
        codes = [e.get("code", "") for e in answer.get("errors", [])]
        if any(a in c for a in allowed for c in codes):
            return None
        if codes and not any(e.get("status", "").startswith("5") or e.get("status") == "429" for e in answer["errors"]):
            break
        time.sleep(3 * (attempt + 1))
    sys.exit(f"{method} {path}\n{run.stdout}\n{run.stderr}")


def every(path):
    """All pages of a list."""
    found = []
    while path:
        page = api("GET", path)
        found += page["data"]
        path = page.get("links", {}).get("next", "").replace("https://api.appstoreconnect.apple.com", "")
    return found


def item(kind, attributes=None, id=None, **relations):
    data = {"type": kind}
    if id: data["id"] = id
    if attributes: data["attributes"] = attributes
    if relations: data["relationships"] = {name: {"data": to} for name, to in relations.items()}
    return {"data": data}


def ref(kind, id): return {"type": kind, "id": id}


def find_app():
    apps = api("GET", f"/v1/apps?filter[bundleId]={LISTING['entry']['bundleId']}")["data"]
    return apps[0]["id"] if apps else sys.exit("No entry on App Store Connect yet (Apps, +).")


def find_version(app, create=False):
    versions = api("GET", f"/v1/apps/{app}/appStoreVersions?filter[platform]=IOS&limit=5")["data"]
    for v in versions:
        if v["attributes"]["versionString"] == VERSION: return v
    editable = [v for v in versions if v["attributes"]["appVersionState"] == "PREPARE_FOR_SUBMISSION"]
    values = {"versionString": VERSION, "releaseType": "MANUAL", "copyright": LISTING["copyright"]}
    if not create: sys.exit(f"No version {VERSION} there yet: run texts first.")
    if editable: return api("PATCH", f"/v1/appStoreVersions/{editable[0]['id']}", item("appStoreVersions", values, editable[0]["id"]))["data"]
    return api("POST", "/v1/appStoreVersions", item("appStoreVersions", {**values, "platform": "IOS"}, app=ref("apps", app)))["data"]


def localized(kind, parent, parent_id, relation, values):
    """Creates or updates one entry per language."""
    there = {l["attributes"]["locale"]: l["id"] for l in every(f"/v1/{parent}/{parent_id}/{kind}?limit=50")}
    for locale, attributes in values.items():
        if locale in there: api("PATCH", f"/v1/{kind}/{there[locale]}", item(kind, attributes, there[locale]))
        else: api("POST", f"/v1/{kind}", item(kind, {"locale": locale, **attributes}, **{relation: ref(parent, parent_id)}))
        print("  ", locale)


def texts():
    app = find_app(); version = find_version(app, create=True); vid = version["id"]
    api("PATCH", f"/v1/appStoreVersions/{vid}", item("appStoreVersions", {"releaseType": "MANUAL", "copyright": LISTING["copyright"]}, vid))
    first = len(api("GET", f"/v1/apps/{app}/appStoreVersions?limit=5")["data"]) == 1
    print("Name, subtitle, privacy policy")
    info = next(i for i in api("GET", f"/v1/apps/{app}/appInfos")["data"] if i["attributes"].get("state") not in ("READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_INFO"))["id"]
    localized("appInfoLocalizations", "appInfos", info, "appInfo", {
        l: {"name": t["name"], "subtitle": t["subtitle"], "privacyPolicyUrl": LISTING["privacyPolicyUrl"]} for l, t in LISTING["languages"].items()})
    print("Description, keywords, links")
    localized("appStoreVersionLocalizations", "appStoreVersions", vid, "appStoreVersion", {
        l: {"description": t["description"], "keywords": t["keywords"], "promotionalText": t["promotionalText"],
            "marketingUrl": LISTING["marketingUrl"], "supportUrl": LISTING["supportUrl"],
            **({} if first else {"whatsNew": t["whatsNew"]})} for l, t in LISTING["languages"].items()})  # the first version has no "What's New"
    print("Categories, age rating, content rights")
    one, two = LISTING["categories"]
    api("PATCH", f"/v1/appInfos/{info}", item("appInfos", None, info, primaryCategory=ref("appCategories", one), secondaryCategory=ref("appCategories", two)))
    api("PATCH", f"/v1/apps/{app}", item("apps", {"contentRightsDeclaration": LISTING["contentRights"]}, app))
    age = api("GET", f"/v1/appInfos/{info}/ageRatingDeclaration")["data"]
    skip = ("Override", "ageRatingOverrideV2", "kidsAgeBand", "gracRating", "developerAgeRating", "socialMediaAgeRestricted")
    # Nothing in the app itself: every question is answered with none or no, except for what listing.json says.
    known = {"alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons", "medicalOrTreatmentInformation",
             "profanityOrCrudeHumor", "sexualContentGraphicAndNudity", "sexualContentOrNudity", "horrorOrFearThemes", "matureOrSuggestiveThemes",
             "violenceCartoonOrFantasy", "violenceRealisticProlongedGraphicOrSadistic", "violenceRealistic"}
    answers = {k: "NONE" if k in known else False for k in age["attributes"] if not any(s in k for s in skip)}
    api("PATCH", f"/v1/ageRatingDeclarations/{age['id']}", item("ageRatingDeclarations", {**answers, **LISTING.get("ageRating", {})}, age["id"]))
    print("Review notes")
    # Who Apple may call: the same person as for the team's other apps. Not written down in here.
    contact = {}
    for other in api("GET", "/v1/apps?limit=50&fields[apps]=name")["data"]:
        for i in api("GET", f"/v1/apps/{other['id']}/appStoreVersions?include=appStoreReviewDetail&limit=3").get("included", []):
            if i["type"] == "appStoreReviewDetails" and i["attributes"].get("contactPhone"):
                contact = {k: i["attributes"][k] for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")}
        if contact: break
    values = {**contact, "demoAccountRequired": False, "notes": LISTING["reviewNotes"]}
    detail = (api("GET", f"/v1/appStoreVersions/{vid}/appStoreReviewDetail") or {}).get("data")
    if detail: api("PATCH", f"/v1/appStoreReviewDetails/{detail['id']}", item("appStoreReviewDetails", values, detail["id"]))
    else: api("POST", "/v1/appStoreReviewDetails", item("appStoreReviewDetails", values, appStoreVersion=ref("appStoreVersions", vid)))
    if not contact: print("  ✗ no contact person found: add one on App Store Connect")


def price():
    app = find_app()
    points = every(f"/v1/apps/{app}/appPricePoints?filter[territory]=CHE&limit=200")
    free = next(p for p in points if float(p["attributes"]["customerPrice"]) == 0)["id"]
    body = item("appPriceSchedules", None, app=ref("apps", app), baseTerritory=ref("territories", "CHE"), manualPrices=[ref("appPrices", "${free}")])
    body["included"] = [item("appPrices", {"startDate": None}, "${free}", appPricePoint=ref("appPricePoints", free))["data"]]
    api("POST", "/v1/appPriceSchedules", body)
    # Not in mainland China: apps there need a registration number of their own.
    countries = [t["id"] for t in every("/v1/territories?limit=200") if t["id"] != "CHN"]
    body = item("appAvailabilities", {"availableInNewTerritories": True}, app=ref("apps", app),
                territoryAvailabilities=[ref("territoryAvailabilities", "${%s}" % c) for c in countries])
    body["included"] = [item("territoryAvailabilities", {"available": True}, "${%s}" % c, territory=ref("territories", c))["data"] for c in countries]
    api("POST", "/v2/appAvailabilities", body)
    print(f"Free in {len(countries)} countries")


def upload(library, file, category, name):
    """Reserve, send, commit, wait until Apple has looked at it."""
    image = api("POST", "/v1/appAssetLibraryImages", item("appAssetLibraryImages", {
        "category": category, "fileName": file.name, "fileSize": file.stat().st_size, "referenceName": name}, assetLibrary=ref("appAssetLibraries", library)))["data"]
    data = file.read_bytes()
    for part in image["attributes"]["uploadOperations"]:
        request = urllib.request.Request(part["url"], data[part["offset"]:part["offset"] + part["length"]], method=part["method"],
                                         headers={h["name"]: h["value"] for h in part["requestHeaders"]})
        urllib.request.urlopen(request, timeout=300).read()
    api("PATCH", f"/v1/appAssetLibraryImages/{image['id']}", item("appAssetLibraryImages", {"uploaded": True}, image["id"]))
    for _ in range(90):
        now = api("GET", f"/v1/appAssetLibraryImages/{image['id']}")["data"]["attributes"]
        if now["state"] not in ("AWAITING_UPLOAD", "UPLOAD_COMPLETE"): break
        time.sleep(4)
    if now["state"] == "FAILED": sys.exit(f"{name}: {now.get('stateDetails')}")
    return image["id"]


def pictures():
    app = find_app(); version = find_version(app)["id"]
    library = api("GET", f"/v1/apps/{app}/assetLibrary")["data"]["id"]
    pages = {l["attributes"]["locale"]: l["id"] for l in every(f"/v1/appStoreVersions/{version}/appStoreVersionLocalizations?limit=50")}
    wanted = []  # (language, type, group, file, category)
    for locale in LISTING["languages"]:
        for group, folders in GROUPS.items():
            for folder, most in folders:
                wanted += [(locale, "APP_SCREENSHOT", group, f, "APP_SCREENSHOTS_AND_PREVIEWS") for f in sorted((STORE / locale / folder).glob("*.jpg"))[:most]]
        wanted += [(locale, "PRODUCT_PAGE_HEADER_ASSET", "DEFAULT_PROFILE", STORE / locale / "header.png", "CREATIVE_ASSETS"),
                   (locale, "APP_STORE_SEARCH_RESULTS_ASSET", "DEFAULT_PROFILE", STORE / locale / "search.png", "CREATIVE_ASSETS")]
    missing = [str(w[3]) for w in wanted if not w[3].exists()]
    if missing or len(wanted) != len(LISTING["languages"]) * 24: sys.exit(f"Pictures are missing, run build.py: {len(wanted)} {missing}")

    old = [p["id"] for page in pages.values() for p in every(f"/v1/appStoreVersionLocalizations/{page}/placements?limit=200")]
    before = [i["id"] for i in every(f"/v1/appAssetLibraries/{library}/images?limit=200")]
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        ids = list(pool.map(lambda w: upload(library, w[3], w[4], f"{VERSION} {w[0]} {w[3].parent.name} {w[3].stem}"), wanted))
        print(f"{len(ids)} pictures uploaded")
        list(pool.map(lambda id: api("DELETE", f"/v1/appAssetLibraryPlacements/{id}"), old))
        list(pool.map(lambda id: api("DELETE", f"/v1/appAssetLibraryImages/{id}", allowed=("STATE_ERROR",)), before))
        placed = list(pool.map(lambda x: api("POST", "/v1/appAssetLibraryPlacements", item(
            "appAssetLibraryPlacements", {"placementType": x[0][1], "placementGroup": x[0][2]}, image=ref("appAssetLibraryImages", x[1]),
            appStoreVersionLocalization=ref("appStoreVersionLocalizations", pages[x[0][0]])))["data"]["id"], zip(wanted, ids)))
    for locale, page in pages.items():
        for group in GROUPS:
            order = [p for w, p in zip(wanted, placed) if w[0] == locale and w[2] == group]
            if order: api("POST", "/v1/appAssetLibraryPlacementOrderingRequests", item("appAssetLibraryPlacementOrderingRequests", {"placementGroup": group},
                          orderedPlacements=[ref("appAssetLibraryPlacements", p) for p in order], appStoreVersionLocalization=ref("appStoreVersionLocalizations", page)))
    print("Placed and in order")


def build():
    app = find_app(); version = find_version(app)["id"]
    builds = api("GET", f"/v1/builds?filter[app]={app}&filter[preReleaseVersion.version]={VERSION}&sort=-uploadedDate&limit=1")["data"]
    if not builds or builds[0]["attributes"]["processingState"] != "VALID": sys.exit(f"Not ready: {builds and builds[0]['attributes']['processingState']}")
    api("PATCH", f"/v1/appStoreVersions/{version}/relationships/build", {"data": ref("builds", builds[0]["id"])})
    print("Build", builds[0]["attributes"]["version"], "attached")


def check():
    app = find_app(); version = find_version(app)
    a = version["attributes"]; print(a["versionString"], a["appVersionState"], a["releaseType"])
    attached = (api("GET", f"/v1/appStoreVersions/{version['id']}/build") or {}).get("data")
    print("build:", attached and attached["attributes"]["version"])
    for l in every(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations?limit=50"):
        count = {}
        for p in every(f"/v1/appStoreVersionLocalizations/{l['id']}/placements?limit=200"):
            key = f"{p['attributes']['placementGroup']} {p['attributes']['state']}"; count[key] = count.get(key, 0) + 1
        print(l["attributes"]["locale"], len(l["attributes"]["description"] or ""), "letters", count)


if len(sys.argv) != 2 or sys.argv[1] not in ("texts", "price", "pictures", "build", "check"): sys.exit(__doc__)
globals()[sys.argv[1]]()
