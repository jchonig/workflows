# workflows

Public reusable GitHub Actions workflows for jchonig repositories.

## Workflows

### docker-build

Builds and pushes a Docker image to both GitHub Container Registry
(ghcr.io) and Docker Hub.

**Usage:**

```yaml
jobs:
  build:
    uses: jchonig/workflows/.github/workflows/docker-build.yml@main
    with:
      image_name: myimage
    secrets:
      DOCKERHUB_USERNAME: ${{ secrets.DOCKERHUB_USERNAME }}
      DOCKERHUB_TOKEN: ${{ secrets.DOCKERHUB_TOKEN }}
```

**Inputs:**

| Name         | Required | Description                                  |
|--------------|----------|----------------------------------------------|
| `image_name` | yes      | Docker image name (e.g. `postfix`, `bind9`)  |
| `tags`       | no       | `docker/metadata-action` tag rules           |
| `build_args` | no       | Build arguments, one `NAME=value` per line   |

**Secrets:**

| Name                 | Required | Description             |
|----------------------|----------|-------------------------|
| `DOCKERHUB_USERNAME` | yes      | Docker Hub username     |
| `DOCKERHUB_TOKEN`    | yes      | Docker Hub access token |

The workflow pushes to `ghcr.io/jchonig/<image_name>` and
`jchonig/<image_name>`. Builds of other branches (topic branch images)
are pushed to ghcr.io only; Docker Hub gets only the default branch's
tags. Pull requests build without pushing.

---

### keepalive

Prevents GitHub from disabling scheduled workflows after 60 days of inactivity.

**Usage:**

```yaml
jobs:
  keepalive:
    if: github.event_name == 'schedule'
    uses: jchonig/workflows/.github/workflows/keepalive.yml@main
    permissions:
      actions: write
```

## Dependency updates

[Renovate](https://docs.renovatebot.com) (`renovate.json`) opens pull
requests for the Actions these workflows use, pinned by digest. This
repository has no CI of its own, and callers use `@main`, so a merged
update takes effect in every caller's next run.
