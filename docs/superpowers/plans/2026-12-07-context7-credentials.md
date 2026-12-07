# Context7 Credentials Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give Pi’s Context7 extension the API key from `~/.pi-container/secrets/context7_api_key` when that file is present.

**Architecture:** The Bash launcher bind-mounts one validated host file at `/run/secrets/context7_api_key` with `ro,Z`. Python bootstrap reads the file inside the container and passes the key to Pi through its environment.

**Tech Stack:** Bash, Python standard library, Docker/Podman, existing `make test` suite.

**Spec:** `docs/superpowers/specs/2026-12-07-context7-credentials-design.md`

## Global Constraints

- Keep Pi’s `/login` flow unchanged. Do not restore generic secret loading, mount other secrets, or bundle the Context7 extension.
- Keep the key out of the image, engine arguments, and logs.
- No file means no mount and no change to startup. A configured but invalid file must fail without exposing its contents.

## Review Focus

- A directory or dangling link where the key belongs must stop the launcher before the engine runs.
- A colon or comma in the host source path must not be interpreted as mount syntax.
- Other files in the same secrets directory must not be mounted.
- A file containing only whitespace or a NUL must not reach Pi as an invalid environment value.
- An inaccessible or invalid UTF-8 file must produce a generic diagnostic, not a traceback with details from the decoder.

---

### Task 1: Wire the Context7 key through the launcher and bootstrap

**Files:** Modify `bin/pi-container`, `bootstrap.py`, and `README.md`; test via `test_launcher.sh` and `test_bootstrap.py`.

**Interfaces:** `bin/pi-container` uses `$HOME/.pi-container/secrets/context7_api_key` as the source; `bootstrap.CONTEXT7_KEY_FILE` is a `pathlib.Path` at `/run/secrets/context7_api_key`. Keep `bootstrap(args: list[str], execvp=os.execvp) -> None` unchanged.

- [x] **Add launcher tests.** Keep the existing no-key assertions. With a fake key and an unrelated sibling file, assert the only `/run/secrets` argument equals `$HOME/.pi-container/secrets/context7_api_key:/run/secrets/context7_api_key:ro,Z` and the arguments contain neither `CONTEXT7_API_KEY` nor the dummy value. Use `expect_launcher_failure` for a directory and a dangling link at the key path; use a temporary HOME containing invalid delimiters to verify rejection before engine run.
- [x] **Add bootstrap tests.** Patch `CONTEXT7_KEY_FILE` to a temporary path and isolate environment changes with `patch.dict`. Capture the value seen by fake `execvp`: a file containing `dummy-context7-key\r\n` yields `dummy-context7-key`, including when it replaces an existing value; a missing file leaves the environment unchanged. Empty/whitespace-only, NUL, invalid UTF-8, and a mocked `PermissionError` fail before `execvp` with a sanitized error. Run all new tests from `__main__`.
- [x] **Verify red.** Run `bash test_launcher.sh` and `python3 test_bootstrap.py`; the launcher must fail the new mount assertion and bootstrap must fail for missing key-loading support.
- [x] **Implement launcher mount.** Build an optional mount argument array. If the source exists or is a symbolic link, require a readable regular file and reject colons/commas in the source path. Do not create a secrets directory or pass the key value to the engine.
- [x] **Implement bootstrap loading.** After UID and umask checks, read `CONTEXT7_KEY_FILE` as UTF-8, treating `FileNotFoundError` as absence. Strip trailing CR/LF; reject whitespace-only values or NUL. Set `os.environ['CONTEXT7_API_KEY']` only after validating the file. Report read/decode/validation failures without printing contents or exposing the underlying exception.
- [x] **Update README.** Replace the blanket no-secret-loading language with the Context7-only exception. Document directory mode `700`, file mode `600`, editing the key file without putting the key on the command line, rebuilding the image, and the existing requirement to install the native extension separately. Note that container processes can access the key and model login is unchanged.
- [ ] **Verify green.** Run `make test` and `git diff --check` from the repo root. Run `make smoke` only if Docker or Podman is available; otherwise report that the actual container mount was not exercised.
- [x] **Commit.** Record the change with `feat: load Context7 credentials from an optional file`, including the approved spec and plan if they are not already tracked.
