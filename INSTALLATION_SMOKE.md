# Installation smoke CI

The `Installation smoke` workflow statically checks repository shell scripts and validates Compose configuration with synthetic data in a disposable directory.
It never executes repository installation or deployment scripts, including their dry-run modes.
The test command is `ci/installation-smoke.sh`, and the workflow is `.github/workflows/installation-smoke.yml`.

## Static and synthetic coverage

| Area | Coverage |
| --- | --- |
| Repository shell scripts | Runs `bash -n` on every tracked or untracked, non-ignored `*.sh` file without executing the script. |
| Sonya non-root Compose configuration | Renders `docker-compose.nonroot.yml` with synthetic values and checks the normalized services, image, environment, ports, mounts, and storage initialization dependency. |
| Sonya root Compose configuration | Renders `docker-compose.root.yml` with synthetic values and checks the normalized services, image, environment, ports, mounts, and absence of storage initialization. |
| Smoke harness network guard | Runs a standalone synthetic `curl | sh` fixture with a network shim and verifies that a `BLOCKED:` diagnostic fails even when the pipeline returns zero. |

The Compose checks invoke the real Docker Compose configuration parser and inspect its normalized JSON output.
They do not inspect shell source to infer installer behavior.
The network fixture is generated test input and contains no repository installer or deployment code.

## Coverage boundary

The smoke checks catch invalid Bash syntax, invalid Compose configuration, missing synthetic value propagation, and a smoke harness that could hide blocked operations behind successful pipelines.
Docker Compose configuration rendering does not require a Docker daemon.
No workflow step executes an installation or deployment shell script, pulls an image, authenticates to a registry, installs host packages, changes host certificates, creates swap, accesses a GPU, or starts a workload.

These checks do not validate installer control flow, interactive prompts, package or Helm command selection, deployment dry-runs, or application behavior.
They also do not prove registry availability, image integrity, NVIDIA driver or toolkit compatibility, GPU operation, Kubernetes scheduling, application startup, endpoint health, or partner-specific network access.
A green result is a fast static regression signal, not a replacement for an operator-approved installation rehearsal in a disposable partner-equivalent environment.

## Validation triggers and GitHub-hosted runner boundary

Only pull requests targeting `main` run automatically on GitHub-hosted `ubuntu-22.04`.
There are no scheduled, manual, branch push, or `pull_request_target` triggers.
Each job checks out the immutable `pull_request.head.sha` from `pull_request.head.repo.full_name`, including the originating fork when applicable.
It does not check out `github.sha`, a GitHub-generated merge commit, or an arbitrary user-supplied ref.
The job token has only `contents: read` permission, requests no secrets or other credentials, and disables persisted Git credentials.
The checkout action is pinned to a full commit SHA, and `RUNNER_ENVIRONMENT` must be `github-hosted`.
Concurrent runs for the same pull request cancel outdated work.
Each captured check has a 45-second command timeout, the test step has a 3-minute limit, and the job has a 5-minute limit.

GitHub provides a fresh managed virtual machine for each job, so no organization runner provisioning or registration is needed.
Do not change `runs-on` to a self-hosted runner or add custom runner labels because pull request code must not execute on organization infrastructure.
Keep `main` protected and require appropriate review for workflow and installer changes.

## Runner prerequisites

The GitHub-hosted Ubuntu 22.04 image includes Bash, Git, GNU coreutils, Python 3, the Docker CLI, and Docker Compose v2.
The script checks Bash, Docker, Git, Python 3, and `timeout`, then verifies Docker Compose v2 before testing.
GNU coreutils supplies `mktemp` and `timeout`.
A Docker daemon, Helm, Kubernetes, NVIDIA drivers, GPUs, and registry credentials are not required.
The test supplies a disabled `DOCKER_HOST` and invokes Docker only for Compose version and configuration rendering.
A synthetic curl shim handles only the standalone network guard fixture.

## Run and reproduce

Open or update a pull request targeting `main` to run the checks on GitHub-hosted `ubuntu-22.04`.
Run the same static and synthetic checks from a Linux checkout with:

```bash
bash ./ci/installation-smoke.sh
```

The script prints the number of passing checks and elapsed seconds.
It creates generated environment files, normalized Compose configuration, and diagnostic logs under a temporary directory and removes them on exit.
Use only the built-in synthetic values and never substitute real partner tokens, certificates, paths, or credentials into this public test.

## Troubleshooting

- `missing prerequisite` identifies a tool that is no longer available in the GitHub-hosted image or a prerequisite assumption that needs correction.
- `Docker Compose v2 is required` means the CLI plugin is absent or unhealthy, and it does not mean that a Docker daemon must be started.
- `SYNTAX FAIL` names the failing script and prints the exact `bash -n` diagnostic to reproduce locally.
- `exited 124` means a captured check exceeded 45 seconds, so inspect its captured output.
- `reported a blocked diagnostic` means a `BLOCKED:` message failed the check even if the command returned zero.
- A Compose rendering failure prints the Docker Compose diagnostic, while a normalized configuration assertion identifies the missing or changed service property.
- A queued job is waiting for GitHub-hosted capacity; do not substitute an organization or self-hosted runner.

For package, registry, GPU, workload, and application-health failures, use the installation guide's operator checks in an approved disposable environment instead of weakening this workflow's public-repository boundary.
