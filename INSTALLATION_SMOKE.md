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
A scheduled green result is a fast regression signal, not a replacement for an operator-approved installation rehearsal in a disposable partner-equivalent environment.
The Sonya listener check is synthetic, and BioEngineX live validation is excluded because it requires a running Sonya network.

## Schedule and trusted code boundary

The workflow runs daily at 06:17 UTC and through manual `workflow_dispatch` on `main` only.
It has no `pull_request`, `pull_request_target`, branch push, or arbitrary-ref trigger.
The checkout is explicitly pinned to `bioturing-org/installation` `main`, and the job token has only `contents: read` permission.
The checkout action is pinned to a full commit SHA, and persisted Git credentials are disabled.
Each test case has a 45-second command timeout, the test step has a 3-minute limit, and the job has a 5-minute limit.

Keep `main` protected and require appropriate review for workflow and installer changes.
Do not add fork code, public workflow inputs, or arbitrary checkout refs to this self-hosted workflow.
The repository and `main` `if` condition is a scope guard only, not a security isolation boundary.

## Required self-hosted runner isolation

An organization administrator must provide an isolated runner before enabling this workflow.
The exact required labels are `self-hosted`, `linux`, `x64`, and `bioturing-installation-smoke`.
The custom `bioturing-installation-smoke` label must belong only to the dedicated runner group for this workflow.

Use a dedicated GitHub runner group restricted to `bioturing-org/installation`, and restrict it to this approved workflow where the runner management platform supports workflow allowlists.
Use a fresh single-tenant VM or equivalent isolated environment for every job and destroy it immediately afterward.
Register the GitHub runner in ephemeral mode and do not reuse its workspace or runner identity.
Provide no persistent credentials, partner configuration, production access, cloud instance credentials, shared caches, or reusable host state.
Provide no route to partner or production networks and no access to internal services.
Allow only the outbound GitHub access required for runner orchestration, the pinned action, and the public repository checkout.
The smoke test itself does not need external package, registry, chart, or NVIDIA downloads.

Runner provisioning, runner-group configuration, firewall policy, branch protection, and any live installation rehearsal remain operator responsibilities.
If the organization cannot enforce a fresh isolated runner and the repository and workflow restrictions above, do not attach a self-hosted runner or describe this workflow as safely configured.

## Runner prerequisites

Use an Ubuntu 22.04 x86-64 guest as the supported smoke-runner image.
Install Bash, Git, GNU coreutils, OpenSSL, Python 3, the Docker CLI, and Docker Compose v2 before registering the runner.
GNU coreutils supplies `base64`, `mktemp`, and `timeout`.
A Docker daemon, Helm, Kubernetes, NVIDIA drivers, GPUs, and registry credentials are not required.
Do not expose a host Docker socket to the job.
The test supplies a disabled synthetic `DOCKER_HOST` and permits the Docker CLI to execute only Compose `version` and `config` operations.

A pending job usually means that no online ephemeral runner has all four required labels.
Check the runner group and its repository restrictions rather than broadening access to a shared runner.

## Run and reproduce

After this workflow reaches trusted `main`, open Actions, select `Installation smoke`, choose `Run workflow`, and select the `main` branch.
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

- `Missing prerequisite` identifies the missing tool and means the runner image must be corrected before retrying.
- `Docker Compose v2 is required` means the CLI plugin is absent or unhealthy, and it does not mean that a Docker daemon must be started.
- `SYNTAX FAIL` names the failing script and prints the exact `bash -n` diagnostic to reproduce locally.
- `exited 124` means a case exceeded 45 seconds, so inspect the captured output for a changed prompt or a newly introduced blocking operation.
- `BLOCKED: unexpected network request` or `BLOCKED: unexpected Docker operation` protects the synthetic boundary and identifies the exact new operation for review.
- `Expected text` indicates an installer behavior assertion failed, and the diagnostic prints the relevant captured output or mocked command log.
- A skipped manual run means the selected ref is not `main`, and no test should be expected to execute.
- A waiting runner must satisfy all isolation rules, and using a general-purpose or persistent runner is not a valid workaround.

For package, registry, GPU, workload, and application-health failures, use the installation guide's operator checks in an approved disposable environment instead of weakening this workflow's public-repository boundary.
