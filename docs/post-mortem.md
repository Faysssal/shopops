# ShopOps Blameless Post-Mortem — EKS CPU Saturation & UI Release Rollback

| Field | Details |
| :--- | :--- |
| **Incident ID** | `inc-20261211003206-14d0f04d` |
| **Date** | December 11, 2026 |
| **Severity** | SEV-2 (Performance degradation risk; zero customer downtime) |
| **Affected Scope** | EKS Cluster `eks-shopops` (`us-east-1`), Namespace `retail`, Service `ui` |
| **Detection & Triage** | Automated via CloudWatch Alarm `shopops-eks-node-high-cpu` (> 75% CPU) -> SNS -> Lambda |
| **Status** | Resolved & Mitigated |

---

## 1. Executive Summary
During high-load validation and release rollout testing on the ShopOps retail platform (`eks-shopops`), worker node CPU utilization spiked above the 75% alert threshold and `ui` traffic surged past pod CPU targets. Automated serverless remediation captured and archived the incident in DynamoDB and S3 with zero errors. Subsequent Kubernetes resilience checks identified missing `livenessProbe` definitions across the 5 retail microservices and required a controlled rollback of `ui` release `v2.0` back to the verified `v1.0` baseline. Customer-facing availability was preserved throughout via Kubernetes `RollingUpdate` (`maxUnavailable: 1`) and Horizontal Pod Autoscaling (`2–5` replicas).

## 2. Root Cause & Contributing Factors
* **Traffic & Startup CPU Burst:** Concurrent HTTP load against `service/ui` combined with Spring Boot container startup pushed worker node CPU past the 75% warning boundary.
* **Initial Autoscaler Configuration Drift:** Prior to remediation, `k8s/ui-hpa.yaml` was capped at `1–3` replicas and contained a YAML indentation defect on the CPU metric selector.
* **Missing Liveness Probes:** All 5 core microservices (`ui`, `catalog`, `carts`, `orders`, `checkout`) shipped with readiness probes only, leaving deadlocked containers without automatic kubelet restart recovery.
* **Platform Observability Constraint:** AWS Academy Learner Lab IAM policies blocked CloudWatch Logs Insights (`logs:StartQuery`) on the observability dashboard, requiring a switch to native DynamoDB metric widgets.

## 3. Incident & Recovery Timeline
* **00:32 UTC — Detection & Automated Remediation:** CloudWatch Alarm `shopops-eks-node-high-cpu` entered `ALARM`, publishing to SNS `shopops-alerts`. Python Lambda `shopops-incident-remediation` executed cleanly (~781 ms cold start, ~270 ms warm), logging incident records to DynamoDB `shopops-incidents` and archiving full JSON payloads to `s3://shopops-incidents-fay13/incidents/`.
* **00:55 UTC — Autoscaling Hardening & Load Verification:** `metrics-server` deployed; `ui-hpa` corrected to `minReplicas: 2`, `maxReplicas: 5` (50% CPU target). Under synthetic `busybox` load, `ui` scaled automatically from `2` to `5` `Running` pods.
* **01:02 UTC — Probe Remediation:** HTTP `livenessProbe` checks (`/actuator/health/liveness` and `/health`) patched across all 5 retail deployments.
* **01:03–01:05 UTC — Controlled Release (`v2.0`):** `deployment/ui` rolled out Revision 3 (`ui-6cdf89b87b`) zero-downtime across 5 pods.
* **01:11 UTC — Autoscaler Cooldown:** After load termination, `ui-hpa` scaled `ui` back down from `5` to `2` replicas.
* **01:13 UTC — Controlled Rollback:** `kubectl rollout undo deployment/ui -n retail` restored Revision 4 (`ui-795d5dc57f`, baseline `v1.0` with probes) cleanly in under 20 seconds with zero pod restarts.

## 4. What Went Well vs. What Needs Improvement
* **Went Well:** Event-driven AWS remediation (CloudWatch -> SNS -> Lambda -> DynamoDB/S3) executed reliably with 0 errors; HPA scaled `2 -> 5 -> 2` automatically; rolling update and rollback caused zero downtime.
* **Needs Improvement:** Catch manifest YAML indentation and missing probes earlier in CI (Jenkins / kubeconform); persist `livenessProbe` patches declaratively in Git rather than relying on imperative `kubectl patch`.

## 5. Preventive Action Items

| Priority | Action Item | Owner | Status |
| :--- | :--- | :--- | :--- |
| **P1** | Keep `ui-hpa.yaml` locked to `minReplicas: 2`, `maxReplicas: 5` in Git | DevOps / SRE | Done |
| **P1** | Enforce both `livenessProbe` and `readinessProbe` on all 5 retail services | Platform Team | Done |
| **P2** | Add automated YAML/manifest linting (`yamllint` / `kubeconform`) to `Jenkinsfile` | CI/CD Team | Planned |
| **P2** | Replace Logs Insights widgets with Learner Lab-compatible DynamoDB/Lambda metrics in `ShopOps-Observability` | Observability | Done |
| **P3** | Run FinOps `scripts/cleanup.sh` before every 4-hour Learner Lab timeout | Operations | Ongoing |