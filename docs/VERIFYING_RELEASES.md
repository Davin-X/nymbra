# Verifying a release

A release publishes these files:

| File | What it proves |
|---|---|
| `Nymbra.dmg` / `Nymbra.zip` | the build itself |
| `Nymbra.dmg.sha256` / `Nymbra.zip.sha256` | the download arrived unmodified |
| the GitHub provenance attestation | the file was built by this repository's release workflow, from that tag, not on someone else's machine |

Nymbra has no Apple Developer ID certificate, so the build is ad-hoc signed,
not notarized, and Gatekeeper refuses it on first launch. That is a separate question
from the three below: checksums and provenance prove *what* you downloaded, not
that Apple reviewed it.

## 1. Checksum

```bash
shasum -a 256 -c Nymbra.dmg.sha256
```

`Nymbra.dmg: OK` means the file matches what was published. Use the checksum
from the release page itself, not from a mirror or a link somebody sent you.

## 2. Build provenance

With the [GitHub CLI](https://cli.github.com) installed:

```bash
gh attestation verify Nymbra.dmg --repo Davin-X/nymbra
```

This checks the attestation the release workflow produced: the file came from a
run of `.github/workflows/release.yml` on a tag in this repository. The workflow
is at that tag, so it can be read.

## 3. macOS Gatekeeper

`spctl` answers the other question — whether Apple has checked the app:

```bash
spctl -a -vvv -t exec /Applications/Nymbra.app
```

It will say `rejected` while the build is not notarized. That is expected. To open it,
use **System Settings → Privacy & Security → Open Anyway**, or remove the
quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/Nymbra.app
```

The README's [install section](../README.md#macos-gatekeeper-unsigned-build) has
the step-by-step version. Two things return after each update while the build is
not signed with a Developer ID: the download arrives quarantined again, and macOS treats the new build
as a new app, so folder access prompts can appear once more.

## What each layer does not cover

- **Checksums** are only as trustworthy as the page you got them from. Compare
  against the release page, not a mirror.
- **Provenance** proves the file was produced by the workflow, from that tag. It
  does not prove the workflow or the tag was trustworthy when it ran; read both
  if that matters.
- **Gatekeeper** proves Apple has reviewed the app. It has not.

No release is GPG-signed. If a detached signature is added later, this page will
say how to check it.
