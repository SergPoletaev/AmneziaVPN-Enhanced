"""Compare completed Benchmark 5 runs. Read-only; no network or OS changes.

Run IDs explicitly select matched direct-exceptions phases. A favorable
automatic report is never a release approval: real browser/manual access
and tunnel lifecycle still require operator confirmation.
"""
import argparse
import json
import math
import statistics
from pathlib import Path

def load(path, run_id):
    rows = [json.loads(line) for line in Path(path).read_text(encoding="utf-8-sig").splitlines() if line.strip()]
    rows = [r for r in rows if r.get("phase_run_id") == run_id]
    phase = [r for r in rows if r.get("kind") == "phase"]
    complete = [r for r in rows if r.get("kind") == "phase_complete"]
    pages = [r for r in rows if r.get("kind") == "page"]
    if len(phase) != 1 or len(complete) != 1:
        raise ValueError("one complete explicitly selected phase required")
    p = phase[0]
    if p.get("benchmark_version") != 5 or p.get("phase") != "direct_exceptions" or p.get("policy_label") != "dynamic":
        raise ValueError("requires Benchmark 5 dynamic direct-exceptions phase")
    sites = p["sites"]
    repeats = p["repeats"]
    if repeats < 3 or not sites or len(set(sites)) != len(sites):
        raise ValueError("requires three repeats and unique host names")
    if complete[0].get("page_count") != len(sites)*repeats or len(pages) != len(sites)*repeats:
        raise ValueError("incomplete phase")
    by = {}
    for row in pages:
        result = row["result"]
        key = (result["site"], row["sample"])
        if key in by or key[0] not in sites or not 1 <= key[1] <= repeats:
            raise ValueError("duplicate or unexpected page")
        if row.get("protocol") != p["protocol"] or row.get("phase") != p["phase"]:
            raise ValueError("inconsistent phase labels")
        by[key] = result
    return p, by

def eligible(r):
    return r.get("classification") == "loaded_no_challenge_detected" and r.get("eligible_for_page_comparison") is True

def wall(r):
    value = r.get("wall_ms")
    if type(value) not in (float,int) or not math.isfinite(value) or value <= 0:
        raise ValueError("invalid comparable wall time")
    return value

def compare(a,b):
    pa,ra = a
    pb,rb = b
    if pa["protocol"] != pb["protocol"] or set(ra) != set(rb):
        raise ValueError("matched protocol, sites and repeats required")
    if pa["protocol"] not in ("AmneziaWG","WireGuard","VLESS"):
        raise ValueError("unsupported protocol")
    oldhash = pa.get("client",{}).get("client_sha256")
    newhash = pb.get("client",{}).get("client_sha256")
    if not oldhash or not newhash or oldhash == newhash:
        raise ValueError("distinct identifiable binaries required")
    data, regressions, uncertain, slow = [], [], [], []
    for site in sorted(pa["sites"]):
        old,new = [],[]
        for key in sorted(k for k in ra if k[0] == site):
            x,y=ra[key],rb[key]
            if eligible(x) and not eligible(y):
                regressions.append({"site":site,"sample":key[1],"candidate":y.get("classification")})
            elif not eligible(x) or not eligible(y):
                uncertain.append({"site":site,"sample":key[1],"baseline":x.get("classification"),"candidate":y.get("classification")})
            else:
                old.append(wall(x));new.append(wall(y))
        if old:
            om,nm=statistics.median(old),statistics.median(new)
            ratio=nm/om
            data.append({"site":site,"matched_samples":len(old),"baseline_ms":om,"candidate_ms":nm,"ratio":round(ratio,4)})
            if ratio>1.10:slow.append(site)
    ratio=statistics.median([d["ratio"] for d in data]) if data else None
    # Conservative project-specific stopping rule, not a scientific claim.
    # An anti-bot challenge never becomes proof that a host is usable.
    if regressions:status="reject_access_regression"
    elif slow:status="reject_site_slowdown"
    elif uncertain or len(data)<3:status="inconclusive_manual_access_check"
    elif ratio is not None and ratio<=0.80:status="candidate_for_manual_review"
    else:status="stop_no_material_gain"
    return {"schema":1,"status":status,"median_site_ratio":ratio,"sites":data,"access_regressions":regressions,
            "unverified_samples":uncertain,"slower_sites":slow,"operator_must_confirm_same_server_rules_and_manual_access":True,
            "release_approved":False}

def main():
    p=argparse.ArgumentParser()
    p.add_argument("baseline")
    p.add_argument("baseline_run_id")
    p.add_argument("candidate")
    p.add_argument("candidate_run_id")
    args=p.parse_args()
    print(json.dumps(compare(load(args.baseline,args.baseline_run_id),load(args.candidate,args.candidate_run_id)),ensure_ascii=False,indent=2))
if __name__=="__main__":main()
