"""Run the instrumented GoogleTest binary and enforce exact LLVM coverage totals."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def check_coverage(report, sources):
    summaries = {Path(file["filename"]).resolve(): file["summary"]
                 for file in report["data"][0]["files"]}
    passed = True
    branches = 0
    for source in sources:
        summary = summaries.get(source)
        if not summary:
            print(f"Missing coverage for {source}")
            passed = False
            continue
        branches += summary["branches"]["count"]
        for metric in ("lines", "branches", "regions", "functions"):
            counts = summary[metric]
            covered, total = counts["covered"], counts["count"]
            print(f"{source.name} {metric}  {covered}/{total}")
            if covered != total or (total == 0 and metric != "branches"):
                passed = False
    if not branches:
        print("No LLVM branch coverage data")
        return False
    return passed


def main(cov, profdata, binary, output, *files):
    sources = [Path(name).resolve(strict=True) for name in files]
    if not sources:
        raise ValueError("No production sources specified")
    output = Path(output)
    output.mkdir(parents=True, exist_ok=True)
    # A previous run must never fill gaps in the current run.
    with tempfile.TemporaryDirectory(dir=output) as temp:
        raw = Path(temp) / "tests.profraw"
        merged = Path(temp) / "tests.profdata"
        subprocess.run([binary], check=True, timeout=180,
                       env={**os.environ, "LLVM_PROFILE_FILE": str(raw)})
        subprocess.run([profdata, "merge", "-sparse", raw, "-o", merged], check=True)
        args = [binary, f"-instr-profile={merged}", *sources]
        data = subprocess.check_output([cov, "export", "-summary-only", *args])
        (output / "summary.json").write_bytes(data)
        subprocess.run([cov, "show", "-format=html", "-show-branches=count",
                        f"-output-dir={output / 'html'}", *args], check=True)
        if not check_coverage(json.loads(data), sources):
            sys.exit("Coverage failed. All four metrics must be 100% in every production file.")


if __name__ == "__main__":
    main(*sys.argv[1:])
