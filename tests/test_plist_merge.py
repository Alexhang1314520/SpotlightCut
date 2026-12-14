#!/usr/bin/env python3
"""测试 spotlight-dev-exclude 的目录扫描、plist 读写、幂等去重、中文/空格路径和父目录精简逻辑。"""

import os
import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT_PATH = Path(__file__).resolve().parent.parent / "spotlight-dev-exclude"


class TestSpotlightDevExclude(unittest.TestCase):
    def setUp(self) -> None:
        self.tmpdir = tempfile.TemporaryDirectory()
        self.root = Path(self.tmpdir.name)
        self.fake_home = self.root / "fake_home"
        self.fake_home.mkdir()
        self.backup_dir = self.root / "backups"
        self.backup_dir.mkdir()

        # 构造模拟用户目录结构（含隐藏 Agent、Library、Documents、Downloads、普通个人目录、中文/空格目录）
        for rel in [
            ".claude",
            ".codex",
            ".dsh",
            ".rustup",
            ".Trash",
            "Library/Application Support/Claude",
            "Library/Application Support/DeepSeek Harness",
            "Library/Caches",
            "Library/Mail",
            "Documents/Codex",
            "Documents/PersonalNotes",
            "Downloads/demo-repo",
            "Downloads/Invoices",
            "Desktop",
            "Applications",
            "Pictures",
            "MyApp",
            "中文项目/node_modules",
            "PersonalPhotos",
        ]:
            (self.fake_home / rel).mkdir(parents=True, exist_ok=True)

        # 为代码项目添加工程特征文件
        (self.fake_home / "MyApp" / "package.json").write_text("{}", encoding="utf-8")
        (self.fake_home / "Downloads" / "demo-repo" / ".git").mkdir()

        # 创建测试用 plist（预先放入一条即将被父目录覆盖的子路径）
        self.plist_path = self.root / "VolumeConfiguration.plist"
        with open(self.plist_path, "wb") as f:
            plistlib.dump(
                {
                    "ConfigurationVolumeUUID": "TEST-UUID",
                    "Exclusions": [
                        str(self.fake_home / "Library/Application Support/Claude"),
                    ],
                },
                f,
                fmt=plistlib.FMT_XML,
            )

    def tearDown(self) -> None:
        self.tmpdir.cleanup()

    def run_cli(self, *args: str) -> subprocess.CompletedProcess:
        env = os.environ.copy()
        env["SPOTLIGHT_PLIST_PATH"] = str(self.plist_path)
        env["SPOTLIGHT_BACKUP_DIR"] = str(self.backup_dir)
        return subprocess.run(
            [str(SCRIPT_PATH), "--home", str(self.fake_home), "--skip-mds-reload", *args],
            env=env,
            text=True,
            capture_output=True,
            check=True,
        )

    def test_dry_run_detects_dev_and_preserves_personal(self) -> None:
        res = self.run_cli("--dry-run")
        out = res.stdout

        # 应排除的目录
        for expected in [
            str(self.fake_home / ".claude"),
            str(self.fake_home / ".dsh"),
            str(self.fake_home / ".rustup"),
            str(self.fake_home / "Library/Application Support"),
            str(self.fake_home / "Library/Caches"),
            str(self.fake_home / "Documents/Codex"),
            str(self.fake_home / "Downloads/demo-repo"),
            str(self.fake_home / "MyApp"),
            str(self.fake_home / "中文项目"),
        ]:
            self.assertIn(expected, out)

        # 应保留的日常目录与系统目录（不可被排除）
        lines = set(out.splitlines())
        for kept in [
            str(self.fake_home / ".Trash"),
            str(self.fake_home / "Desktop"),
            str(self.fake_home / "Documents"),
            str(self.fake_home / "Documents/PersonalNotes"),
            str(self.fake_home / "Downloads"),
            str(self.fake_home / "Downloads/Invoices"),
            str(self.fake_home / "Applications"),
            str(self.fake_home / "Pictures"),
            str(self.fake_home / "PersonalPhotos"),
            str(self.fake_home / "Library/Mail"),
        ]:
            self.assertNotIn(kept, lines)

    def test_apply_idempotent_prune_and_restore(self) -> None:
        # 第一次应用：应新增条目，并精简掉已被 Application Support 覆盖的 Claude 子项
        res1 = self.run_cli("--apply")
        self.assertIn("精简冗余子项 1 项", res1.stdout)

        with open(self.plist_path, "rb") as f:
            data1 = plistlib.load(f)

        exclusions = data1["Exclusions"]
        self.assertIn(str(self.fake_home / "Library/Application Support"), exclusions)
        self.assertNotIn(str(self.fake_home / "Library/Application Support/Claude"), exclusions)
        self.assertIn(str(self.fake_home / "中文项目"), exclusions)

        # 第二次应用：应完全幂等（新增 0，精简 0）
        res2 = self.run_cli("--apply")
        self.assertIn("新增排除 0 项，精简冗余子项 0 项", res2.stdout)

        # 验证 --keep 白名单生效
        res_keep = self.run_cli("--dry-run", "--keep", str(self.fake_home / "MyApp"))
        self.assertNotIn(str(self.fake_home / "MyApp"), res_keep.stdout.splitlines())

        # 验证 --restore 回滚功能（回滚到第一次应用前最初的备份）
        backups = sorted(self.backup_dir.glob("VolumeConfiguration.plist.bak.*"))
        self.assertGreaterEqual(len(backups), 1)
        self.run_cli("--restore", str(backups[0]))
        with open(self.plist_path, "rb") as f:
            restored = plistlib.load(f)
        self.assertEqual(
            restored["Exclusions"],
            [str(self.fake_home / "Library/Application Support/Claude")],
        )


if __name__ == "__main__":
    unittest.main()
