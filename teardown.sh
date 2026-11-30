#!/usr/bin/env bash
# ./teardown.sh [prefix]  - delete obs, then app (it imports the data stack export), then data
set -uo pipefail
export AWS_PAGER=""
P="${1:-sis3}"; REGION="${AWS_REGION:-us-east-1}"; cd "$(dirname "$0")"
LOG="$P-teardown-log.txt"; exec > >(tee -a "$LOG") 2>&1
for S in "$P-obs" "$P-app" "$P-data"; do
  echo "== delete $S"; aws cloudformation delete-stack --region $REGION --stack-name $S
  aws cloudformation wait stack-delete-complete --region $REGION --stack-name $S && echo "$S deleted"
done
echo "== CHECK (all must be empty)"
aws cloudformation list-stacks --region $REGION --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE DELETE_FAILED \
  --query "StackSummaries[?starts_with(StackName,'$P-')].StackName" --output text
aws ecs list-clusters --region $REGION --query 'clusterArns' --output text
aws elbv2 describe-load-balancers --region $REGION --query 'LoadBalancers[].LoadBalancerName' --output text
aws ecr describe-repositories --region $REGION --query "repositories[?contains(repositoryName,'$P')].repositoryName" --output text
aws dynamodb list-tables --region $REGION --query 'TableNames' --output text
aws sqs list-queues --region $REGION --query 'QueueUrls' --output text
aws cloudwatch describe-alarms --region $REGION --alarm-name-prefix "$P-obs" --query 'MetricAlarms[].AlarmName' --output text
aws cloudwatch list-dashboards --region $REGION --dashboard-name-prefix "$P-obs" --query 'DashboardEntries[].DashboardName' --output text
aws logs describe-log-groups --region $REGION --query "logGroups[?contains(logGroupName,'$P-')].logGroupName" --output text
echo "TEARDOWN DONE"
