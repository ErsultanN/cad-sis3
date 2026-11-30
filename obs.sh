#!/usr/bin/env bash
# Practice 8: observability on top of SIS 3.   ./obs.sh you@example.com [prefix]
# 1) deploy.sh (idempotent: updates the data stack with EMF metrics + X-Ray, brings the app up)
# 2) stack <prefix>-obs: SNS e-mail alarm topic, 2 alarms, dashboard, 2 saved Logs Insights queries
set -euo pipefail
export AWS_PAGER=""
EMAIL="${1:?usage: ./obs.sh you@example.com [prefix]}"; P="${2:-sis3}"; REGION="${AWS_REGION:-us-east-1}"
D="$P-data"; A="$P-app"; O="$P-obs"; cd "$(dirname "$0")"
LOG="$P-obs-log.txt"; exec > >(tee -a "$LOG") 2>&1
echo "== $(date -u +%FT%TZ) obs prefix=$P email=$EMAIL"
[ "${SKIP_DEPLOY:-0}" = 1 ] || ./deploy.sh "$P"
cfn-lint templates/*.yaml 2>/dev/null || true
out(){ aws cloudformation describe-stacks --region $REGION --stack-name $1 --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue" --output text; }
res(){ aws cloudformation describe-stack-resource --region $REGION --stack-name $1 --logical-resource-id $2 --query StackResourceDetail.PhysicalResourceId --output text; }
FN=$(res $D ConsumerFn); QN=$(out $D QueueUrl); QN=${QN##*/}; DN=$(out $D DlqUrl); DN=${DN##*/}
ALB=$(res $A Alb); LBF=${ALB#*loadbalancer/}
echo "function=$FN queue=$QN dlq=$DN alb=$LBF"
echo "== observability stack $O"
aws cloudformation deploy --region $REGION --stack-name $O --template-file templates/obs.yaml --no-fail-on-empty-changeset \
  --tags Project=$P Environment=lab Owner=yersultan --parameter-overrides AlarmEmail="$EMAIL" ConsumerFnName="$FN" ConsumerLogGroup="/aws/lambda/$D-consumer" \
  QueueName="$QN" DlqName="$DN" LoadBalancerFullName="$LBF" ClusterName=$(out $A ClusterName) ServiceName=$(out $A ServiceName)
mkdir -p dashboards
aws cloudwatch get-dashboard --region $REGION --dashboard-name "$O-dashboard" --query DashboardBody --output text | python3 -m json.tool > dashboards/$O-dashboard.json
echo "dashboard JSON exported to dashboards/$O-dashboard.json"
echo "SNS subscription status (must become Confirmed after you click the link in the e-mail):"
aws sns list-subscriptions-by-topic --region $REGION --topic-arn $(out $O AlarmTopicArn) --query 'Subscriptions[].[Endpoint,SubscriptionArn]' --output text
echo "DASHBOARD: https://$REGION.console.aws.amazon.com/cloudwatch/home?region=$REGION#dashboards/dashboard/$O-dashboard"
echo "OBS DONE ($P)"
