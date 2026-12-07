#!/usr/bin/env python3
"""Enforce non-root execution and private file creation, then launch Pi."""

import os
import sys
from pathlib import Path


CONTEXT7_KEY_FILE = Path("/run/secrets/context7_api_key")


def load_context7_key() -> None:
    try:
        key = CONTEXT7_KEY_FILE.read_bytes().decode("utf-8").rstrip("\r\n")
    except FileNotFoundError:
        return
    except (OSError, UnicodeError):
        raise RuntimeError("Cannot read the Context7 key file as UTF-8") from None

    if not key.strip() or "\0" in key:
        raise RuntimeError("Context7 key file is empty or contains a NUL byte")
    os.environ["CONTEXT7_API_KEY"] = key


def bootstrap(args: list[str], execvp=os.execvp) -> None:
    if os.geteuid() == 0:
        raise RuntimeError("Pi must not run as UID 0; use a non-root container user")
    os.umask(0o077)
    load_context7_key()
    execvp("pi", ["pi", *args])


if __name__ == "__main__":
    bootstrap(sys.argv[1:])
