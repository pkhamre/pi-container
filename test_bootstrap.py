#!/usr/bin/env python3
import os
import tempfile
from pathlib import Path
from unittest.mock import patch

import bootstrap


def test_bootstrap_executes_pi() -> None:
    events = []
    with patch.object(bootstrap.os, "geteuid", return_value=1000), patch.object(bootstrap.os, "umask") as umask:
        bootstrap.bootstrap(["--version"], execvp=lambda program, args: events.append((program, args)))
        umask.assert_called_once_with(0o077)
    assert events == [("pi", ["pi", "--version"])]


def test_root_is_rejected_before_exec() -> None:
    with patch.object(bootstrap.os, "geteuid", return_value=0):
        events = []
        try:
            bootstrap.bootstrap([], execvp=lambda *args: events.append(args))
        except RuntimeError as error:
            assert "UID 0" in str(error)
        else:
            raise AssertionError("expected UID 0 rejection")
        assert events == []


def test_private_file_creation() -> None:
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        previous = os.umask(0o022)
        try:
            with patch.object(bootstrap.os, "geteuid", return_value=1000):
                def create_state(*args):
                    (root / "auth.json").write_text("{}")
                    (root / "sessions").mkdir()
                bootstrap.bootstrap([], execvp=create_state)
            assert (root / "auth.json").stat().st_mode & 0o777 == 0o600
            assert (root / "sessions").stat().st_mode & 0o777 == 0o700
        finally:
            os.umask(previous)


def test_context7_key_is_exported_before_exec() -> None:
    with tempfile.TemporaryDirectory() as directory:
        key_file = Path(directory) / "context7_api_key"
        key_file.write_bytes(b"dummy-context7-key\r\n")
        with (
            patch.object(bootstrap, "CONTEXT7_KEY_FILE", key_file),
            patch.object(bootstrap.os, "geteuid", return_value=1000),
            patch.object(bootstrap.os, "umask"),
            patch.dict(os.environ, {"CONTEXT7_API_KEY": "old-key"}),
        ):
            seen = []
            bootstrap.bootstrap([], execvp=lambda *_: seen.append(os.environ["CONTEXT7_API_KEY"]))
            assert seen == ["dummy-context7-key"]


def test_missing_context7_file_preserves_environment() -> None:
    with tempfile.TemporaryDirectory() as directory:
        with (
            patch.object(bootstrap, "CONTEXT7_KEY_FILE", Path(directory) / "missing"),
            patch.object(bootstrap.os, "geteuid", return_value=1000),
            patch.object(bootstrap.os, "umask"),
            patch.dict(os.environ, {"CONTEXT7_API_KEY": "existing-key"}),
        ):
            seen = []
            bootstrap.bootstrap([], execvp=lambda *_: seen.append(os.environ["CONTEXT7_API_KEY"]))
            assert seen == ["existing-key"]


def test_invalid_context7_key_stops_before_exec() -> None:
    with tempfile.TemporaryDirectory() as directory:
        key_file = Path(directory) / "context7_api_key"
        for content in (b"", b"  \r\n", b"dummy-context7-key\x00", b"dummy-context7-key\xff", None):
            if content is None:
                key_file.unlink()
                key_file.mkdir()  # Reading a directory raises an OSError even as root.
            else:
                key_file.write_bytes(content)
            with (
                patch.object(bootstrap, "CONTEXT7_KEY_FILE", key_file),
                patch.object(bootstrap.os, "geteuid", return_value=1000),
                patch.object(bootstrap.os, "umask"),
            ):
                def unexpected_exec(*_):
                    raise AssertionError("Pi started with an invalid Context7 key")

                try:
                    bootstrap.bootstrap([], execvp=unexpected_exec)
                except RuntimeError as error:
                    assert "Context7" in str(error)
                    assert "dummy-context7-key" not in str(error)
                    assert error.__cause__ is None
                    assert error.__context__ is None or error.__suppress_context__
                else:
                    raise AssertionError("expected invalid Context7 key rejection")


if __name__ == "__main__":
    test_context7_key_is_exported_before_exec()
    test_missing_context7_file_preserves_environment()
    test_invalid_context7_key_stops_before_exec()
    test_bootstrap_executes_pi()
    test_root_is_rejected_before_exec()
    test_private_file_creation()
    print("bootstrap checks passed")
