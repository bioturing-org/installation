# Installation smoke CI

The `Installation smoke` workflow checks the public partner installation paths with synthetic data in a disposable directory.
It is deliberately fast and does not perform a live installation.
The test entrypoint is `ci/installation-smoke.sh`, and the workflow is `.github/workflows/installation-smoke.yml`.

## Supported installation path inventory

| Installation path | Documented entrypoint | Smoke coverage |
| --- | --- | --- |
| Docker or Containerd standalone | `bash ./install.docker.sh` in `README.docker.md` | Runs the real top-level route and both Ubuntu and RHEL CPU installer logic with synthetic answers. Package, service, registry, and container commands are mocked. |
| Vanilla Kubernetes | `bash ./install.k8s.sh` in `README.md` | Runs the real entrypoint through Helm installation with synthetic certificates and command logging. GPU, registry, repository, and cluster commands are mocked. |
| MicroK8s | `bash ./install.k8s.sh` in `README.md` | Runs the real entrypoint through the MicroK8s Helm path, including the Let's Encrypt branch. Host commands are mocked. |
| Sonya application stack | `prepare_sonya.sh`, `validate_sonya.sh`, and `deploy_sonya.sh` menu 1 in `sonya_deployment/README.md` | Copies the templates to a temporary directory, prepares synthetic non-root configuration, runs read-only validation, and performs the documented deployment dry-run. Docker Compose performs real configuration rendering. |
| BioEngineX companion service | `prepare_bioenginex.sh` and `deploy_bioenginex.sh` menu 1 in `sonya_deployment/README.md` | Prepares synthetic paths and checks the documented dry-run command. GPU, Docker network, and container operations are not executed. |
| Optional CA trust helper | `bash ./cert/install.sh` in the root guides | Receives Bash syntax coverage only because trusting certificates changes host state. |
| Other shell installation variants | Scripts under `biocolab`, `bioproxy`, `bioturing_ecosystem`, and `ecosystem*` directories | Every tracked shell script receives Bash syntax coverage, but these variants do not receive behavioral entrypoint coverage from this workflow. |

## Coverage boundary

The smoke checks catch invalid Bash syntax, broken interactive prompt flow, missing input propagation, wrong installer routing, and invalid Compose configuration.
The mocked command assertions also show which package, registry, container, or Helm operation each installer intended to run.
Docker Compose configuration rendering is real and does not require a Docker daemon.
No workflow step pulls an image, authenticates to a registry, installs host packages, changes host certificates, creates swap, accesses a GPU, or starts a workload.

This workflow does not prove registry availability, image integrity, NVIDIA driver or toolkit compatibility, GPU operation, Kubernetes scheduling, application startup, endpoint health, or partner-specific network access.
A green result is a fast regression signal, not a replacement for an operator-approved installation rehearsal in a disposable partner-equivalent environment.
The Sonya listener check is synthetic, and BioEngineX live validation is excluded because it requires a running Sonya network.

## Validation triggers and GitHub-hosted runner boundary

Pull requests targeting `main` run automatically on GitHub-hosted `ubuntu-22.04`.
The workflow also runs daily at 06:17 UTC and through manual `workflow_dispatch` on `main` only.
It has no `pull_request_target`, branch push, public workflow input, or arbitrary checkout ref trigger.
Pull request jobs check out the event's GitHub-generated merge SHA from the public base repository, while scheduled and manual jobs check out `main`.
The job token has only `contents: read` permission, requests no secrets or other credentials, and disables persisted Git credentials.
The checkout action is pinned to a full commit SHA, and `RUNNER_ENVIRONMENT` must be `github-hosted`.
Each test case has a 45-second command timeout, the test step has a 3-minute limit, and the job has a 5-minute limit.

GitHub provides a fresh managed virtual machine for each job, so no organization runner provisioning or registration is needed.
Do not change `runs-on` to a self-hosted runner or add custom runner labels because pull request code must not execute on organization infrastructure.
Keep `main` protected and require appropriate review for workflow and installer changes.
Scheduled and manual runs retain their repository and `main` scope guard so a manual run against another ref is skipped.

## Runner prerequisites

The GitHub-hosted Ubuntu 22.04 image includes Bash, Git, GNU coreutils, OpenSSL, Python 3, the Docker CLI, and Docker Compose v2, and the workflow verifies each prerequisite before testing.
GNU coreutils supplies `base64`, `mktemp`, and `timeout`.
A Docker daemon, Helm, Kubernetes, NVIDIA drivers, GPUs, and registry credentials are not required.
The test supplies a disabled synthetic `DOCKER_HOST` and permits the Docker CLI to execute only Compose `version` and `config` operations.

## Run and reproduce

Open or update a pull request targeting `main` to run the checks on GitHub-hosted `ubuntu-22.04`.
After this workflow reaches trusted `main`, open Actions, select `Installation smoke`, choose `Run workflow`, and select the `main` branch for a manual run.
A manual run against another ref is skipped by design.
The daily schedule uses the default-branch workflow and also checks out `main` explicitly.

Run the same synthetic checks from a Linux checkout with:

```bash
bash ./ci/installation-smoke.sh
```

The script prints the number of passing checks and elapsed seconds.
It creates generated configuration, certificates, data directories, command logs, and disabled Docker configuration under a temporary directory and removes them on exit.
Use only the built-in synthetic values and never substitute real partner tokens, certificates, paths, or credentials into this public test.

## Troubleshooting

- `Missing prerequisite` identifies a tool that is no longer available in the GitHub-hosted image or a workflow prerequisite assumption that needs correction.
- `Docker Compose v2 is required` means the CLI plugin is absent or unhealthy, and it does not mean that a Docker daemon must be started.
- `SYNTAX FAIL` names the failing script and prints the exact `bash -n` diagnostic to reproduce locally.
- `exited 124` means a case exceeded 45 seconds, so inspect the captured output for a changed prompt or a newly introduced blocking operation.
- `BLOCKED: unexpected network request` or `BLOCKED: unexpected Docker operation` protects the synthetic boundary and identifies the exact new operation for review.
- `Expected text` indicates an installer behavior assertion failed, and the diagnostic prints the relevant captured output or mocked command log.
- A skipped manual run means the selected ref is not `main`, and no test should be expected to execute.
- A queued job is waiting for GitHub-hosted capacity; do not substitute an organization or self-hosted runner.

For package, registry, GPU, workload, and application-health failures, use the installation guide's operator checks in an approved disposable environment instead of weakening this workflow's public-repository boundary.
