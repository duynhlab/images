# static

A runtime base for statically linked binaries: CA certificates, time zone data,
the base filesystem layout and a non-root user. There is no shell, no package
manager and no libc. It is built with [apko](https://github.com/chainguard-dev/apko)
from public [Wolfi](https://github.com/wolfi-dev/os) packages, not from a
Dockerfile.

| Quick facts | |
|---|---|
| Image | `ghcr.io/duynhlab/images/static:X.Y.Z`, `linux/amd64` + `linux/arm64`, about 0.4 MB |
| Packages | `ca-certificates-bundle`, `tzdata`, `wolfi-baselayout`, pinned in `apko.lock.json` |
| User | `65532:65532` (`nonroot`), working directory `/` |
| Environment | `SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt` |
| Reproducible | same `apko.yaml` and lock file → same digest (two clean builds compared on every PR) |
| Scanned | Grype fails the build at severity `high` or above |

## Using it

The binary must be static (`CGO_ENABLED=0` for Go). Copy it to an absolute path
and keep the entrypoint in exec form, because there is no shell to resolve one:

```dockerfile
FROM ghcr.io/duynhlab/images/static:X.Y.Z@sha256:<digest>
COPY --from=builder /app/service /usr/local/bin/service
ENTRYPOINT ["/usr/local/bin/service"]
```

The image already runs as `65532`, so no `USER` line is needed. Anything that
execs a shell in the container (a `sh -c` probe, `kubectl exec ... sh`) does not
work; use an HTTP or gRPC probe.

## Changing it

- **New package or setting:** edit `apko.yaml`, run `make lock IMAGE=static`,
  commit both files, add a `CHANGELOG.md` entry. A lock file that does not match
  `apko.yaml` fails the build.
- **Newer packages (security fixes):** run `make lock IMAGE=static` and commit
  the lock file if it changed.
- **Check locally:** `make digest IMAGE=static` twice must print one digest;
  `make scan IMAGE=static` runs the same Grype check as CI. Both need the apko
  release pinned in the root `Makefile`.

## What to know about Wolfi

- Public Wolfi removes package versions that are not the latest and are older
  than six months. A release tag older than that may no longer rebuild; the
  image already pushed stays pullable by digest. Re-lock regularly.
- Chainguard decides which packages stay in public Wolfi. The three packages
  here are part of every Wolfi image, but check that a package's definition
  still exists in `wolfi-dev/os` before adding it.
- The image carries the licences of its packages (MIT, MPL-2.0, CC-PDDC). The
  SBOMs written to `.out/static.sbom/` by `make build` list them.
