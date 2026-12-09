"""Prints the useful part of an .ips crash report: the reason and the crashed thread."""
import json
import sys

text = open(sys.argv[1]).read()
header, _, body = text.partition("\n")
print(header[:300])
report = json.loads(body)
print("exception:", json.dumps(report.get("exception")))
print("termination:", json.dumps(report.get("termination")))
print("asi:", json.dumps(report.get("asi")))
images = report.get("usedImages", [])
for thread in report.get("threads", []):
    if not thread.get("triggered"):
        continue
    for frame in thread.get("frames", [])[:40]:
        image = images[frame.get("imageIndex", 0)].get("name", "?") if images else "?"
        print(f"  {image}  {frame.get('symbol', '?')}  +{frame.get('symbolLocation', '')}  {frame.get('sourceFile', '')}:{frame.get('sourceLine', '')}")
