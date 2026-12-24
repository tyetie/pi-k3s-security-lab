# pi-k3s-security-lab

`pi-k3s-security-lab` is a hardened, single-node K3s security lab on ARM64 (Raspberry Pi 5) that layers eBPF-based Cilium network isolation, enforcing Kyverno admission control, continuous Trivy Operator auditing, and GitHub Actions config/secret scanning into one reproducible baseline. Every policy, test fixture, and verification script is sanitized for public portfolio review with zero hardcoded IPs, tailnet hostnames, credentials, or personal identifiers.

> **Sanitization notice:** This repository contains no real LAN IPs, Tailscale hostnames, Wi-Fi details, emails, kubeconfigs, or certificates. Use sanitized placeholders (such as `<YOUR_PI_HOST>` and `<YOUR_KUBECONFIG_PATH>`) in local documentation or overrides, and keep live credentials excluded via [.gitignore](.gitignore).

## Architecture

```mermaid
flowchart LR
    K3s["K3s on ARM64 (Raspberry Pi 5) - Node: <YOUR_PI_HOST>"]
    Cilium["Cilium CNI - Default-Deny + Scoped Allow (lab-workloads)"]
    Kyverno["Kyverno Admission Control (Enforce Mode)"]
    TrivyOp["Trivy Operator - In-Cluster ConfigAuditReports"]
    CI["GitHub Actions CI - Trivy Config & Secret Scan"]

    subgraph Policies["Declarative Controls"]
        direction TB
        NP["NetworkPolicies: default-deny, DNS egress, frontend->backend:8080"]
        KP["ClusterPolicies: disallow-privileged, disallow-latest, require-resources"]
    end

    K3s --> Cilium
    Cilium --> Kyverno
    Kyverno --> TrivyOp
    CI -->|"Pre-merge Gate on main & PRs"| K3s
    NP -.-> Cilium
    KP -.-> Kyverno
```

## Security Controls

| Layer / Component | Policy / File | Mode / Scope | What It Enforces |
| --- | --- | --- | --- |
| **Network Isolation (Cilium CNI)** | [policies/networkpolicies/00-default-deny.yaml](policies/networkpolicies/00-default-deny.yaml) | `lab-workloads` (all pods) | Default-deny baseline blocking all `Ingress` and `Egress` traffic unless explicitly allowed. |
| **DNS Egress Allowlist** | [policies/networkpolicies/10-allow-dns.yaml](policies/networkpolicies/10-allow-dns.yaml) | `lab-workloads` (all pods) | Permits only `UDP/53` and `TCP/53` egress to pods in the `kube-system` namespace (`kubernetes.io/metadata.name: kube-system`). |
| **East-West Micro-Segmentation** | [policies/networkpolicies/20-allow-frontend-to-backend.yaml](policies/networkpolicies/20-allow-frontend-to-backend.yaml) | `app: backend` in `lab-workloads` | Permits `TCP/8080` ingress strictly from pods carrying the `app: frontend` label. |
| **Privilege & Host Namespace Block** | [policies/kyverno/disallow-privileged.yaml](policies/kyverno/disallow-privileged.yaml) | `Enforce` (`background: true`), `Pod` in `lab-workloads` | Rejects privileged containers (`securityContext.privileged: true`) and blocks `hostNetwork`, `hostPID`, and `hostIPC`. |
| **Image Tag Pinning** | [policies/kyverno/disallow-latest-tag.yaml](policies/kyverno/disallow-latest-tag.yaml) | `Enforce` (`background: true`), `Pod` in `lab-workloads` | Rejects `:latest` and untagged container images via `require-image-tag` (`!*:latest && *:*/*`). |
| **Resource Quotas per Container** | [policies/kyverno/require-resources.yaml](policies/kyverno/require-resources.yaml) | `Enforce` (`background: true`), `Pod` in `lab-workloads` | Requires explicit CPU and memory `requests` and `limits` on every container to reduce noisy-neighbor/DoS risk. |
| **Runtime Audit** | Trivy Operator (`configauditreports`) | `lab-workloads` | Continuously generates Kubernetes `ConfigAuditReport` objects for deployed workloads inside the cluster. |
| **Static Config & Secret Gate** | [.github/workflows/ci.yml](.github/workflows/ci.yml) | Push & PR to `main` | Runs `aquasecurity/trivy-action@v0.36.0` (`scanners: config,secret`, `severity: HIGH,CRITICAL`, `exit-code: "1"`), skipping only the intentional negative fixture `manifests/bad-pod.yaml`. |
| **Hardened Workload Baseline** | [manifests/good-deployment.yaml](manifests/good-deployment.yaml) | `lab-workloads` (`backend`) | Reference deployment running `nginx:1.27-alpine` non-root (`runAsUser: 1000`), `RuntimeDefault` seccomp, `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `capabilities.drop: ["ALL"]`, explicit CPU/memory requests & limits, and writable `emptyDir` mounts (`/tmp`, `/var/cache/nginx`, `/var/run`). |
| **Repository Secret Hygiene** | [.gitignore](.gitignore) | Local repo | Blocks `.kube/`, `*.key`, `*.pem`, `*.crt`, `.env`, and `__pycache__/` from being committed. |

## Verification & Proof

Ensure `KUBECONFIG` points to your cluster (for example, `export KUBECONFIG=<YOUR_KUBECONFIG_PATH>`) and the `lab-workloads` namespace, Cilium, Kyverno, and Trivy Operator are installed.

### Automated Control Check

Run [scripts/verify-controls.sh](scripts/verify-controls.sh) to verify Kyverno policies, confirm server-side admission rejection of [manifests/bad-pod.yaml](manifests/bad-pod.yaml), list active NetworkPolicies, and count Trivy Operator `ConfigAuditReport` objects:

```bash
chmod +x scripts/verify-controls.sh
./scripts/verify-controls.sh
```

Expected stages:

1. `[1/3]` Prints active `ClusterPolicy` entries (`disallow-latest-tag`, `disallow-privileged-containers`, `require-resources`).
2. `[2/3]` Confirms `PASS: bad-pod.yaml rejected` via `kubectl apply --dry-run=server`.
3. `[3/3]` Lists the three `NetworkPolicy` resources and prints the `configauditreports` count in `lab-workloads`.

### Positive & Negative Admission Tests

```bash
# Negative test (expected: rejected by Kyverno admission webhook)
kubectl apply --dry-run=server -f manifests/bad-pod.yaml

# Positive test (expected: accepted by API server and Kyverno policies)
kubectl apply --dry-run=server -f manifests/good-deployment.yaml

# Deploy the compliant backend fixture and inspect Trivy Operator audit output
kubectl apply -f manifests/good-deployment.yaml
kubectl get configauditreports -n lab-workloads
```

### Local CI-Equivalent Scan

Match [.github/workflows/ci.yml](.github/workflows/ci.yml) locally before opening a pull request:

```bash
trivy fs --scanners config,secret --severity HIGH,CRITICAL --exit-code 1 \
  --skip-files manifests/bad-pod.yaml .
```

## Repository Layout

| Path | Purpose |
| --- | --- |
| [policies/kyverno/disallow-privileged.yaml](policies/kyverno/disallow-privileged.yaml) | `Enforce` policy blocking privileged containers and host namespaces |
| [policies/kyverno/disallow-latest-tag.yaml](policies/kyverno/disallow-latest-tag.yaml) | `Enforce` policy forbidding `:latest` and untagged images |
| [policies/kyverno/require-resources.yaml](policies/kyverno/require-resources.yaml) | `Enforce` policy requiring CPU/memory requests and limits |
| [policies/networkpolicies/00-default-deny.yaml](policies/networkpolicies/00-default-deny.yaml) | Namespace-wide default-deny ingress and egress policy |
| [policies/networkpolicies/10-allow-dns.yaml](policies/networkpolicies/10-allow-dns.yaml) | Scoped DNS egress rule to `kube-system` on TCP/UDP `53` |
| [policies/networkpolicies/20-allow-frontend-to-backend.yaml](policies/networkpolicies/20-allow-frontend-to-backend.yaml) | Scoped ingress rule from `app: frontend` to `app: backend` on TCP `8080` |
| [manifests/bad-pod.yaml](manifests/bad-pod.yaml) | Intentional negative test fixture (`busybox:latest`, `privileged: true`, no resource limits) |
| [manifests/good-deployment.yaml](manifests/good-deployment.yaml) | Hardened reference Deployment (`nginx:1.27-alpine`, non-root, read-only rootfs, dropped caps) |
| [scripts/verify-controls.sh](scripts/verify-controls.sh) | End-to-end verification script for Kyverno, admission denial, NetworkPolicies, and Trivy reports |
| [.github/workflows/ci.yml](.github/workflows/ci.yml) | GitHub Actions workflow running Trivy config and secret scans |
| [.trivyignore](.trivyignore) | Kept intentionally empty after scoping exclusions to `skip-files` in CI |
| [.gitignore](.gitignore) | Prevents commits of kubeconfigs, private keys, certs, and `.env` files |

## OpSec & Lessons Learned

- **Scope CI exclusions to files, not global rule IDs:** Early commits tried suppressing `KSV-0014`, `KSV-0017`, and `KSV-0118` inside [.trivyignore](.trivyignore) so the intentional negative fixture (`manifests/bad-pod.yaml`) would pass CI. That silently weakened scanning for every other manifest. Replacing those suppressions with `skip-files: manifests/bad-pod.yaml` in [.github/workflows/ci.yml](.github/workflows/ci.yml) kept [.trivyignore](.trivyignore) empty and preserved full Trivy rule coverage across real workloads.
- **Test admission control server-side, not just statically:** `kubectl apply --dry-run=server` exercises the live Kyverno validating webhook without persisting broken pods in the cluster, making negative regression checks safe to run repeatedly in [scripts/verify-controls.sh](scripts/verify-controls.sh).
- **Read-only root filesystems need explicit writable mounts:** Hardening [manifests/good-deployment.yaml](manifests/good-deployment.yaml) with `readOnlyRootFilesystem: true` and `runAsNonRoot: true` requires dedicated `emptyDir` mounts for `/tmp`, `/var/cache/nginx`, and `/var/run` so the container starts cleanly without relaxing security context defaults.
- **Keep cluster access artifacts out of Git history:** Kubeconfigs (`.kube/`), TLS keys/certs (`*.key`, `*.pem`, `*.crt`), and environment files (`.env`) are blocked by [.gitignore](.gitignore), and node access details remain placeholders so the repo can be shared publicly without exposing network topology.
