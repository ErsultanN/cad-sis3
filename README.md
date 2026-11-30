# SIS 3 - reproducible messaging + container system (CloudFormation)

Two stacks, linked by an export (`<prefix>-data-TopicArn`):

| Stack | Template | Contents |
|---|---|---|
| `<prefix>-data` | `templates/data.yaml` | SNS topic -> SQS queue (+ DLQ, maxReceiveCount 5) -> Lambda idempotent consumer (conditional put) -> DynamoDB; least-privilege role; log group with retention |
| `<prefix>-app` | `templates/app.yaml` | ECR (immutable tags, lifecycle policy: keep 5) -> ECS Fargate service (2 tasks) behind an ALB; execution role and task role are separate; log group with retention |

## Deploy (one command, AWS CloudShell, region us-east-1)
    ./deploy.sh            # prefix sis3
    ./deploy.sh sis3b      # a second copy under a new stack name (reproducibility test)

## Test and clean up
    ./test.sh [prefix]       # good order, duplicate, poison message -> DLQ
    ./teardown.sh [prefix]   # deletes obs, app, then data; prints empty checks

## Validate before deploy
    cfn-lint templates/*.yaml

## CI/CD (Practice 7)
Every push to `main` runs `.github/workflows/deploy.yml`: lint + unit tests, then (job `deploy`, environment `production`) GitHub Actions assumes the AWS role `gha-deploy-sis3` through OIDC (no access keys), builds the image tagged with the commit SHA, pushes it to ECR and updates the `sis3-app` stack through its CloudFormation template (new task definition revision, rolling update with circuit breaker).
- One-time AWS setup: `iam/setup-oidc.sh` (OIDC provider + role). Trust policy: `iam/trust-policy.json`; permissions: `iam/permissions-policy.json`.
- Prerequisite: the stacks exist (`./deploy.sh` once).

## Observability (Practice 8)
    ./obs.sh you@example.com      # deploy.sh + stack <prefix>-obs: SNS e-mail topic, 2 alarms, dashboard, 2 saved Logs Insights queries
    ./obs-test.sh                 # traffic with trace header, custom metric, alarms reach ALARM, Logs Insights query, X-Ray service graph
    ./budget.sh you@example.com   # monthly cost budget, alerts at 50 % and 100 %
- Custom metrics: the Lambda consumer prints Embedded Metric Format lines (namespace `SIS3/Orders`, dimension `Service`; OrdersSaved, OrdersDuplicate, OrdersFailed). Logs are one JSON object per line.
- Alarms: DLQ not empty (`AWS/SQS`) and OrdersFailed >= 1 (custom metric); both notify the SNS topic `sis3-alarms` (e-mail subscription must be confirmed).
- Dashboard: widgets for traffic, errors, latency, saturation and an alarm widget; the exported JSON is `dashboards/sis3-obs-dashboard.json` (`aws cloudwatch get-dashboard`).
- Tracing: active tracing on the Lambda function and on the SNS topic (X-Ray). Service map: client -> Lambda -> function (3 nodes).
- Saved Logs Insights queries: `errors-by-type`, `p95-duration` (defined in `templates/obs.yaml`).

## Notes
- No secrets in templates; environment differences are parameters (`ImageTag`, `DesiredCount`, `LogRetentionDays`, VPC/subnets).
- Tags are immutable: to ship a new image use a new tag, e.g. `IMAGE_TAG=v2 ./deploy.sh`.
- Lab shortcuts: public IPs on tasks (no NAT gateway), HTTP only. Production: private subnets, HTTPS listener.
- Nothing is created by hand in the console; if something is wrong, fix the template and redeploy.
