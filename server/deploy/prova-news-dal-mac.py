"""PocKoBook News: the end-to-end test from the Mac, through Caddy, against the real server.

    NEWS_TOKEN=... python3 server/deploy/prova-news-dal-mac.py [--url URL] [--out FOLDER]
                                                               [--latest]

Asks the server for an edition now (POST /v1/refresh), follows the job printing each phase
and its counts, then downloads the edition and every photo, checks the edition with
news.edition.validate and prints what is in it: articles by theme, how many were not written
by the AI (`written: false`), how many stories were left out, the sources that failed, the
photos, and how long each phase took. With --latest nothing is asked for: the latest edition
is downloaded and checked. With --out the edition (edizione.json) and its photos are saved in
FOLDER, to be read.

The service token comes only from the environment and is never printed.
Exit code 0 if everything passed, 1 otherwise.
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from news import edition  # noqa: E402

POLL_SECONDS = 5
MAX_WAIT = 4 * 3600  # the service ends a job itself after three hours
JPEG = b"\xff\xd8\xff"


def fetch(url, token, method="GET"):
    """(status, body as bytes); (None, None) with no network or no answer in time."""
    req = urllib.request.Request(url, method=method, data=b"" if method == "POST" else None)
    req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()
    except OSError:
        return None, None


def call(url, token, method="GET"):
    """(status, the JSON of the answer, or None when it is not JSON)."""
    status, body = fetch(url, token, method)
    try:
        return status, json.loads(body.decode("utf-8"))
    except (AttributeError, ValueError):
        return status, None


def follow(base, token, job):
    """The job when it has ended (or None), and [(phase, seconds)] in the order they came."""
    phases = []
    start = last = time.time()
    seen = None
    while time.time() - start < MAX_WAIT:
        status, got = call("%s/v1/jobs/%s" % (base, job), token)
        now = time.time()
        if status != 200 or not isinstance(got, dict):
            print("  il lavoro non risponde (stato %s)" % status)
            if status == 404:  # the service restarted: its jobs are gone
                return None, phases
            time.sleep(POLL_SECONDS)
            continue
        shown = (got.get("state"), got.get("phase"), got.get("done"), got.get("total"))
        if shown != seen:
            if seen is not None and shown[:2] != seen[:2]:
                phases.append((seen[1] or seen[0], now - last))
                last = now
            print("  %5.0f s  %-8s %-10s %s/%s" % (now - start, shown[0], shown[1] or "-",
                                                    shown[2], shown[3]))
            seen = shown
        if got.get("state") in ("done", "error"):
            return got, phases
        time.sleep(POLL_SECONDS)
    print("  ancora in corso dopo %d secondi: smetto di aspettare" % MAX_WAIT)
    return None, phases


def report(base, token, edition_id, out):
    """Download, check and describe the edition. True if everything in it is right."""
    status, body = fetch("%s/v1/editions/%s" % (base, edition_id), token)
    if status != 200:
        print("FALLITO: l'edizione %s risponde %s" % (edition_id, status))
        return False
    try:
        obj = json.loads(body.decode("utf-8"))
    except ValueError:
        print("FALLITO: l'edizione non è JSON")
        return False
    good, where = edition.validate(obj)
    if good is None:
        print("FALLITO: la forma dell'edizione è sbagliata in %s" % where)
        return False
    if out:
        os.makedirs(out, exist_ok=True)
        with open(os.path.join(out, "edizione.json"), "wb") as f:
            f.write(body)
    articles = {a["id"]: a for a in obj["articles"]}
    names = {t["id"]: t["name"] for t in obj["themes"]}
    print("edizione %s (%s), %d byte, %d articoli" % (obj["id"], obj["kind"], len(body),
                                                      len(articles)))
    for page in obj["pages"]:
        print("  %-28s %d" % (names[page["theme"]], len(page["articles"])))
    front = obj["front"]
    lead = articles.get(front["lead"])
    print("  apertura: %s" % (lead["title"] if lead else "nessuna"))
    print("  in prima pagina: %d di spalla, %d brevi"
          % (len(front["secondary"]), len(front["briefs"])))
    unwritten = [a for a in obj["articles"] if not a["written"]]
    print("  non scritti dall'AI (written: false): %d" % len(unwritten))
    for a in unwritten:
        print("    - %s" % a["title"])
    print("  nuovi rispetto all'edizione prima: %d" % sum(1 for a in obj["articles"] if a["new"]))
    sizes = [sum(len(p) for p in a["paragraphs"]) for a in obj["articles"]]
    if sizes:
        print("  caratteri per articolo: da %d a %d, in media %d"
              % (min(sizes), max(sizes), sum(sizes) // len(sizes)))
    with_sources = [len(a["sources"]) for a in obj["articles"]]
    print("  articoli da più di una fonte: %d" % sum(1 for n in with_sources if n > 1))

    ok = True
    photos = [a["photo"] for a in obj["articles"] if "photo" in a]
    total = 0
    for photo in photos:
        status, data = fetch("%s/v1/editions/%s/img/%s" % (base, obj["id"], photo["file"]),
                             token)
        if status != 200 or not data.startswith(JPEG):
            print("FALLITO: la foto %s risponde %s" % (photo["file"], status))
            ok = False
            continue
        total += len(data)
        if out:
            with open(os.path.join(out, photo["file"]), "wb") as f:
                f.write(data)
    print("  foto: %d su %d articoli, %d KB in tutto" % (len(photos), len(articles),
                                                         total // 1024))
    if out:
        print("  salvata in %s" % out)
    return ok


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", required=True)
    parser.add_argument("--out")
    parser.add_argument("--latest", action="store_true")
    args = parser.parse_args()
    token = os.environ.get("NEWS_TOKEN")
    if not token:
        print("NEWS_TOKEN non è impostata")
        return 1
    base = args.url.rstrip("/")

    status, health = call(base + "/v1/health", token)
    if status != 200 or not isinstance(health, dict) or health.get("ok") is not True:
        print("FALLITO: health risponde %s" % status)
        return 1
    print("health: modello %s, effort %s, ultima edizione %s, in corso %s"
          % (health.get("model"), health.get("effort"), health.get("latest"),
             health.get("running")))
    if health.get("last_failure"):
        failure = health["last_failure"]
        print("  ultimo fallimento: %s (%s) %s" % (failure.get("error"), failure.get("kind"),
                                                  failure.get("detail") or ""))
    if health.get("source_failures"):
        print("  fonti fallite all'ultima lettura: %s"
              % ", ".join("%s (%s)" % pair
                          for pair in sorted(health["source_failures"]["sources"].items())))

    if args.latest:
        if not health.get("latest"):
            print("FALLITO: non c'è ancora un'edizione")
            return 1
        return 0 if report(base, token, health["latest"], args.out) else 1

    status, got = call(base + "/v1/refresh", token, "POST")
    if status != 202 or not isinstance(got, dict) or not got.get("job"):
        print("FALLITO: refresh risponde %s" % status)
        return 1
    print("lavoro %s" % got["job"])
    start = time.time()
    job, phases = follow(base, token, got["job"])
    print("durata: %d secondi" % (time.time() - start))
    for phase, seconds in phases:
        print("  %-10s %5.0f s" % (phase, seconds))
    if job is None:
        return 1
    if job["state"] != "done":
        print("FALLITO: %s %s" % (job.get("error"), job.get("detail") or ""))
        return 1
    print("tipo %s, cambiata: %s, storie lasciate fuori: %s, avvisi: %s"
          % (job.get("kind"), job.get("changed"), job.get("left_out"), job.get("warnings")))
    for failure in job.get("failures") or []:
        print("  fonte fallita: %s (%s)%s" % (failure.get("source"), failure.get("error"),
                                               " " + failure["what"] if failure.get("what") else ""))
    return 0 if report(base, token, job["edition"], args.out) else 1


if __name__ == "__main__":
    sys.exit(main())
