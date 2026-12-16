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

---

### project-sweep

Not a reusable workflow: it runs hourly in this repository and keeps
the [Open work](https://github.com/users/jchonig/projects/1) project
in step with all of jchonig's repositories:

* Every open pull request, Renovate's included, is on the project;
  pull requests that are merged or closed are archived.
* A draft item "Vulnerability scan failing: `<repo>`" is on the project
  while the latest completed `Vulnerability Scan` run on a
  repository's default branch failed, and is deleted once a run
  passes.
* Each pull request's and scan item's `Source` field, which must exist
  on the project, is set to Renovate, Own PR, Contributor PR or
  Vulnerability scan, so the board can be grouped into a swimlane per
  source.
* Every open issue, except Renovate's dependency dashboards, is on the
  project; closed issues are archived. A newly added issue's `Issue
  status` field is Bug or Enhancement when it has that label, and New
  otherwise. An issue still in New moves to Bug or Enhancement once it
  gets that label; the sweep never changes any other status, so moves
  made on the board stick. A board view with
  `Issue status` as its column field and the filter `is:issue` shows
  them, apart from the pull requests.

Archived repositories are skipped. New repositories are picked up
without changes to them. Items can lag by up to an hour; run the
workflow by hand to sync now.

**Secret:** `PROJECT_TOKEN`, a classic personal access token with the
`project`, `read:org` and `read:discussion` scopes, from the user who
owns the project; `gh project item-list` refuses to run without the
two read scopes. The workflow's own token can't write to a user's
project. The sweep only sees public repositories: covering private
ones would take a classic `repo` scope, which grants full write access
to every repository.
