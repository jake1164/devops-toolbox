# Releasing

| Event | Build and test | Publish |
|---|---|---|
| Pull request, push to `main`, weekly schedule | Yes | No |
| New `vMAJOR.MINOR.PATCH` tag | Yes | Yes |
| Any other tag | No | No |

Nothing publishes `latest`, branch or commit tags, and nothing deploys.

## Steps

1. Move the **Unreleased** entries in `CHANGELOG.md` under a heading such as `## [0.1.0] - YYYY-MM-DD`, add an empty **Unreleased** section, and merge to `main`.
2. Tag the merged commit:

   ```sh
   git switch main && git pull
   git tag -a v0.1.0 -m "Release v0.1.0"
   git push origin refs/tags/v0.1.0
   ```

3. After the first release, set the package to public in GHCR and confirm that it is linked to this repository.

The workflow refuses to publish if the commit is not on `main`, the version already exists, or GHCR gives any answer other than a clear "not found". It then pushes the same image that passed the tests, after comparing image IDs.

Pull requests transfer the tested image to a fresh read-only runner and compare Docker image IDs using the same steps as publication. Keep the build, verification and publication runners aligned. This job does not push to the registry.

If a run fails **before** the push, retry only transient failures. If the workflow needs a change, merge the fix and use the next patch tag. If it fails **after** the push, the version is taken: fix the cause and release the next patch version. Never move or reuse a tag.

## Verify a release

```sh
gh attestation verify oci://ghcr.io/jake1164/devops-toolbox:v0.1.0 --repo jake1164/devops-toolbox
docker buildx imagetools inspect ghcr.io/jake1164/devops-toolbox:v0.1.0
```

The image labels record the version, commit and build time. Provenance and SBOM attestations are stored on GitHub, because pushing them to GHCR would add `sha256-…` tags. For tools that watch for updates, such as WUD, match `^v\d+\.\d+\.\d+$`.

## Vulnerability policy

- A **high or critical** vulnerability **with a fix available** fails the build. Rebuild to pick up the fix.
- Everything else is reported in the run summary and does not fail the build. Debian images always have many matches without a fix, and most do not apply here.
- To accept a finding, add it to `.grype.yaml` with the reason and a review date.
- The weekly run rebuilds and scans `main`. It does not update published images: when it finds a relevant fix, release a new patch version.

## GitHub settings to apply by hand

The workflow cannot enforce these:

1. **Tag ruleset** for `v*`: block updates and deletions. This stops a version tag from being moved.
2. **Branch ruleset** for `main`: require a pull request and the *Build, test and scan* check, and block force pushes and deletions.
3. **Actions:** require actions to be pinned to a full commit SHA.
4. **Dependabot:** turn on alerts and security updates.
5. **Optional:** add a `release` environment with yourself as a required reviewer, and reference it from the publish job.

Image signing with a separate key is a possible later addition. The provenance attestation is already signed.
