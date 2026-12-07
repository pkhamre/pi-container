# Context7 credentials for pi-container

## Intent and scope

Use the same file-to-environment workflow as opencode-container, with a Pi-specific key file at `~/.pi-container/secrets/context7_api_key`. Keep Pi’s `/login` flow unchanged. Do not restore generic secret loading, mount other secrets, or bundle the Context7 extension.

## Approaches

- **Pi-specific file (selected):** matches OpenCode’s setup without coupling the launchers or requiring a flag on every run.
- **Reuse the OpenCode file:** avoids duplicate key storage but couples the two launchers.
- **Explicit file flag:** supports per-run selection but requires changing how Pi is launched.

## Design and verification

- If the host file is absent, launch Pi as before. If present, require a readable regular file and mount only that file at `/run/secrets/context7_api_key` with `ro,Z`.
- Bootstrap reads the mounted file as UTF-8, strips trailing line endings, and sets `CONTEXT7_API_KEY` before executing Pi. A configured but empty or unreadable key fails startup without printing the value. The native Context7 extension, when installed, reads the variable.
- Keep the key out of the image, engine arguments, and logs. Document private file permissions and note that processes inside the container can access the configured key.
- Use a dummy key in tests to verify the launcher mounts just this file, the bootstrap exports the key without its trailing newline, and startup still works without a key. Cover invalid file handling and run the existing launcher and bootstrap tests.
