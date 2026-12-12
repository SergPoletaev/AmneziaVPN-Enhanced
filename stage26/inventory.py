"""Full tracked-tree brand occurrence inventory, without dumping source or secrets."""
from pathlib import Path
import subprocess, re, json, sys
root=Path(sys.argv[1])
paths=subprocess.check_output(["git","ls-files","-z"],cwd=root).decode().split("\0")
brand=re.compile(r"amnezia|vopren",re.I)
rows=[]
binary=[]
for p in paths:
    if not p: continue
    f=root/p
    if not f.is_file(): continue
    raw=f.read_bytes()
    if b"\0" in raw[:8192]:
        if brand.search(p): binary.append(p)
        continue
    try: lines=raw.decode("utf-8-sig").splitlines()
    except UnicodeError: continue
    hits=[i+1 for i,line in enumerate(lines) if brand.search(line)]
    if hits or brand.search(p):
        rows.append({"path":p,"matches":len(hits),"line_numbers":hits,"path_match":bool(brand.search(p))})
print(json.dumps({"tracked_files":len(paths)-1,"files_with_brand_occurrences":len(rows),"binary_paths_with_brand":binary,"review":rows},ensure_ascii=False,indent=2))
