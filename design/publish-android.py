"""Run on the download host, with the signed APK in a private staging folder."""
import fcntl
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import time


APK = "NewDesk-1.5.5-arm64.apk"
BUILD = APK + ".build"
SHA = APK + ".sha256"
MANIFEST = "android-release.json"


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            sha.update(block)
    return sha.hexdigest()


def make_patch(base, stage):
    target = stage / APK
    patch = stage / "patch.tmp"
    restored = stage / "verify.apk"
    source = base / APK
    old = int((base / BUILD).read_text())
    sha = digest(source)
    if sha != (base / SHA).read_text().strip():
        raise ValueError(f"基线 {old} 校验失败")
    cmd = ["zstd", "-q", "-f", "--single-thread", f"--patch-from={source}"]
    subprocess.run(cmd + ["-1", target, "-o", patch], check=True)
    if patch.stat().st_size >= target.stat().st_size:
        patch.unlink()
        return None
    subprocess.run(cmd + ["-d", patch, "-o", restored], check=True)
    if digest(restored) != digest(target):
        raise ValueError(f"补丁 {old} 回放校验失败")
    restored.unlink()
    key = digest(patch)
    print(f"已验证构建 {old} 的补丁，{patch.stat().st_size} 字节")
    patch.rename(stage / (key + ".zst"))
    return {"from": old, "base_sha256": sha, "sha256": key}


def publish(stage, live, backups, build, expected, preview=False):
    # Serialize publishers from all workstations, including the baseline check.
    with (live.parent / ".android-publish.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        current = int((live / BUILD).read_text())
        if digest(stage / APK) != expected:
            raise ValueError("上传的 APK 摘要不符")
        if digest(live / APK) != (live / SHA).read_text().strip():
            raise ValueError("线上包与 SHA-256 记录不符，停止发布")
        if build == current and (live / SHA).read_text().strip() == expected:
            print("该安装包已发布")
            return
        if not current < build < 1000:
            raise ValueError(f"线上版本为 {current}，请选择更高的构建号")
        (stage / BUILD).write_text(f"{build}\n")
        (stage / SHA).write_text(expected + "\n")
        patches = []
        # Include up to two older delta-capable builds for users who skip releases.
        bases = [live]
        seen = {current}
        for path in sorted(backups.glob("desk-dl-*/" + BUILD), reverse=True):
            if len(bases) >= 3:
                break
            if not (path.parent / APK).is_file() or not (path.parent / SHA).is_file():
                continue
            number = path.read_text().strip()
            if number.isdecimal() and 91 <= int(number) < current and int(number) not in seen:
                bases.append(path.parent)
                seen.add(int(number))
        for base in bases:
            try:
                patch = make_patch(base, stage)
            except ValueError as error:
                if base == live:
                    raise
                print(f"跳过历史包 {base.name}，{error}")
                continue
            if patch:
                patches.append(patch)
        release = dict(build=build, sha256=expected, patches=patches)
        (stage / MANIFEST).write_text(json.dumps(release) + "\n")
        if preview:
            return
        names = [APK, SHA, MANIFEST, BUILD]
        backup = backups / (time.strftime("desk-dl-%Y%m%d-%H%M%S-android-") + str(current))
        backup.mkdir(mode=0o700)
        for name in names:
            if (live / name).exists():
                shutil.copy2(live / name, backup / name)
        for file in stage.glob("*.zst"):
            file.chmod(0o644)
            file.replace(live / file.name)
        try:
            # The build marker is the final commit point for update checks.
            for name in names:
                (stage / name).chmod(0o644)
                (stage / name).replace(live / name)
            if digest(live / APK) != expected:
                raise ValueError("上线后 APK 摘要不符")
        except BaseException:
            for name in names:
                if (backup / name).exists():
                    shutil.copy2(backup / name, stage / name)
                    (stage / name).replace(live / name)
                elif (live / name).exists():
                    (live / name).unlink()
            raise
        # Keep previously issued URLs working beyond the download token lifetime.
        active = {p["sha256"] + ".zst" for p in patches}
        for path in live.glob("*.zst"):
            if len(path.stem) == 64 and path.name not in active and time.time() - path.stat().st_mtime > 86400:
                path.unlink()
        print(f"已发布 Android {build}，旧包备份在 {backup}")


if __name__ == "__main__":
    stage = Path(sys.argv[1])
    publish(stage, Path("/opt/desk-hub/dl"), Path("/opt/backups"),
            int(sys.argv[2]), sys.argv[3], "--preview" in sys.argv[4:])
