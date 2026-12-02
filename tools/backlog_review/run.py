"""Run AloneLife regression suites in a disposable copy (Python 3.9+)."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import uuid

EXPECTED = {"audit": 31, "boundary": 37, "deep": 13, "pagination": 41}
USER_DIR = "AloneLife_BacklogLab"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("godot", type=Path, help="Path to Godot 4.7.2 executable (Windows: console exe)")
    parser.add_argument("--suite", choices=(*EXPECTED, "all"), default="all")
    parser.add_argument("--mode", choices=("headless", "d3d12"), default="headless")
    parser.add_argument("--timeout", type=int, default=300, help="Timeout in seconds per process")
    args = parser.parse_args()
    if args.mode == "d3d12" and os.name != "nt":
        parser.error("D3D12 mode requires Windows")
    engine = args.godot.resolve(strict=True)
    here = Path(__file__).resolve().parent
    source = here.parents[1]
    root = Path(tempfile.mkdtemp(prefix="alone-backlog-review-")).resolve()
    project = root / "project"
    project.mkdir()
    print("Disposable project:", project, "\nLogs:", root, flush=True)
    # Copy only runtime inputs; never copy caches, tools, archives, or real saves.
    for name in ("assets", "audio", "fonts", "scripts", "scenes", "data"):
        shutil.copytree(source / name, project / name, ignore=shutil.ignore_patterns(".godot", "__pycache__"))
    for name in ("project.godot", "icon.svg", "icon.svg.import"):
        shutil.copy2(source / name, project / name)
    cfg = project / "project.godot"
    text = cfg.read_text(encoding="utf-8")
    # Refuse unexpected project config instead of risking a shared user directory.
    if text.count('config/name="Alonelife"') != 1 or re.search(r"(?m)^config/(?:use_custom_user_dir|custom_user_dir_name)\s*=", text):
        raise RuntimeError("Unexpected project config; use the unmodified formal project as source")
    cfg.write_text(text.replace('config/name="Alonelife"',
                               f'config/name="AloneLife-review-{uuid.uuid4().hex}"\n'
                               f'config/use_custom_user_dir=true\nconfig/custom_user_dir_name="{USER_DIR}"', 1), encoding="utf-8")
    for item in (here / "tests").iterdir():
        if item.suffix in (".gd", ".tscn"):
            dest = project / item.name
            if dest.exists():
                raise RuntimeError(f"Test filename collision: {dest}")
            shutil.copy2(item, dest)
    def isolated_env(label):
        home = root / label
        home.mkdir()
        env = dict(os.environ)
        for key in ("HOME", "APPDATA", "LOCALAPPDATA", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME",
                    "XDG_STATE_HOME", "XDG_RUNTIME_DIR", "TMP", "TEMP", "TMPDIR"):
            directory = home / key.lower()
            directory.mkdir(mode=0o700)
            env[key] = str(directory)
        data = Path(env["APPDATA" if os.name == "nt" else "XDG_DATA_HOME"])
        env.update(ALONELIFE_REVIEW_PROJECT=project.as_posix(), ALONELIFE_REVIEW_USER=(data / USER_DIR).as_posix())
        return env
    def launch(label, flags, env):
        log = root / (label + ".log")
        with log.open("wb") as out:
            try:
                process = subprocess.run([str(engine), "--path", str(project), *flags], cwd=root, env=env,
                                         stdout=out, stderr=subprocess.STDOUT, timeout=args.timeout)
                return process.returncode, log.read_text(encoding="utf-8", errors="replace")
            except subprocess.TimeoutExpired:
                print(f"TIMEOUT {label}; see {log}", flush=True)
                return 124, log.read_text(encoding="utf-8", errors="replace")
    code, log = launch("import", ["--headless", "--import"], isolated_env("import-env"))
    if code != 0 or re.search(r"(?m)^(?:SCRIPT ERROR|ERROR):", log):
        print("Import failed; see", root / "import.log", flush=True)
        return 2
    flags = (["--headless", "--resolution", "1152x648"] if args.mode == "headless" else
             ["--rendering-method", "forward_plus", "--rendering-driver", "d3d12", "--resolution", "1152x648", "--audio-driver", "Dummy"])
    failed = False
    for suite in EXPECTED if args.suite == "all" else (args.suite,):
        print(f"Running {suite} ({args.mode})", flush=True)
        code, log = launch(suite + "-" + args.mode, flags + [f"res://{suite}.tscn"], isolated_env(suite + "-env"))
        matches = re.findall(r"(?m)^RESULT\s+(\d+) passed / (\d+) failed", log)
        result = matches[-1] if len(matches) == 1 else None
        errors = re.findall(r"(?m)^(?:SCRIPT ERROR|ERROR):.*", log)
        # A missing summary, incomplete assertions or abnormal exit is a failure.
        passed = code == 0 and result == (str(EXPECTED[suite]), "0") and not re.search(r"(?m)^FAIL ", log) and not re.search(r"(?m)^SCRIPT ERROR:", log)
        print(f"{'PASS' if passed else 'FAIL'} {suite}: exit={code}, result={result}, engine_error_lines={len(errors)}", flush=True)
        # Some boundary probes deliberately exercise failed loads; retain all engine messages for review.
        failed |= not passed
    print("Evidence retained at", root, flush=True)
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
