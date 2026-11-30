#!/usr/bin/env bash
# Practice 8 checks: custom metric, trace, alarms reach ALARM, Logs Insights query.   ./obs-test.sh [prefix]
set -uo pipefail
export AWS_PAGER=""
P="${1:-sis3}"; REGION="${AWS_REGION:-us-east-1}"; D="$P-data"; O="$P-obs"; cd "$(dirname "$0")"
LOG="$P-obs-test-log.txt"; exec > >(tee -a "$LOG") 2>&1
o(){ aws cloudformation describe-stacks --region $REGION --stack-name $1 --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue" --output text; }
TOPIC=$(o $D TopicArn); START=$(date +%s)
pub(){ # publish with an X-Ray trace header (the CLI adds it when these two variables are set)
  TID="1-$(printf '%08x' $(date +%s))-$(openssl rand -hex 12)"
  AWS_LAMBDA_FUNCTION_NAME=sis3-trace-demo _X_AMZN_TRACE_ID="Root=$TID;Parent=$(openssl rand -hex 8);Sampled=1" \
    aws sns publish --region $REGION --topic-arn "$TOPIC" --message "$1" --query MessageId --output text; echo "   trace id: $TID"; }
echo "== 1. traffic: 3 good orders (one duplicate) with a trace header"
pub "{\"orderId\":\"o-$START-1\",\"item\":\"book\"}"; pub "{\"orderId\":\"o-$START-2\",\"item\":\"pen\"}"; pub "{\"orderId\":\"o-$START-1\",\"item\":\"book\"}"
echo "== 2. poison message (makes the alarms fire)"; pub "{\"orderId\":\"bad-$START\",\"poison\":true}"
echo "== 3. waiting for the custom metric (about 2 min)"; sleep 120
aws cloudwatch list-metrics --region $REGION --namespace SIS3/Orders --query 'Metrics[].[Namespace,MetricName,Dimensions[0].Name]' --output text
echo "== 4. waiting for alarms (up to 9 min)"
for i in $(seq 1 18); do
  S=$(aws cloudwatch describe-alarms --region $REGION --alarm-name-prefix "$O" --query 'MetricAlarms[].[AlarmName,StateValue]' --output text | tr '\t' '=' | tr '\n' ' ')
  echo "  $((i*30))s  $S"; echo "$S" | grep -q 'dlq-not-empty=ALARM' && echo "$S" | grep -q 'orders-failed=ALARM' && break; sleep 30
done
echo "== 5. Logs Insights: errors by type"
QID=$(aws logs start-query --region $REGION --log-group-name /aws/lambda/$D-consumer --start-time $((START-60)) --end-time $(date +%s) \
  --query-string 'fields @timestamp, orderId, error | filter result = "FAILED" | stats count() as failures by error | sort failures desc' --query queryId --output text)
sleep 12
aws logs get-query-results --region $REGION --query-id $QID --output json | python3 -c 'import sys,json; r=json.load(sys.stdin); print("status:",r["status"]); [print({f["field"]:f["value"] for f in row if f["field"]!="@ptr"}) for row in r["results"]]'
echo "== 6. X-Ray service graph (services seen in the last 15 min)"
aws xray get-service-graph --region $REGION --start-time $(date -u -d '-15 min' +%FT%TZ) --end-time $(date -u +%FT%TZ) \
  --query 'Services[].[Name,Type]' --output text
echo "TRACES: https://$REGION.console.aws.amazon.com/cloudwatch/home?region=$REGION#xray:traces"
echo "SERVICE MAP: https://$REGION.console.aws.amazon.com/cloudwatch/home?region=$REGION#xray:service-map"
echo "OBS TESTS DONE"
