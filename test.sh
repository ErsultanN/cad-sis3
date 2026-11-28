#!/usr/bin/env bash
# ./test.sh [prefix]  - good order, duplicate, poison message -> DLQ
set -uo pipefail
export AWS_PAGER=""
P="${1:-sis3}"; REGION="${AWS_REGION:-us-east-1}"; D="$P-data"; cd "$(dirname "$0")"
LOG="$P-test-log.txt"; exec > >(tee -a "$LOG") 2>&1
o(){ aws cloudformation describe-stacks --region $REGION --stack-name $D --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text; }
TOPIC=$(o TopicArn); Q=$(o QueueUrl); DLQ=$(o DlqUrl); T=$(o TableName)
pub(){ aws sns publish --region $REGION --topic-arn "$TOPIC" --message "$1" --query MessageId --output text; }
n(){ aws dynamodb scan --region $REGION --table-name $T --select COUNT --query Count --output text; }
echo "TEST1 publish order a-100";           pub '{"orderId":"a-100","item":"book"}'
echo "TEST2 publish SAME order a-100 again"; pub '{"orderId":"a-100","item":"book"}'
sleep 20
echo "items in table (expect 1): $(n)"
echo "TEST3 poison message";                pub '{"orderId":"a-bad","poison":true}'
echo "waiting up to 8 min for 5 failed receives (visibility timeout 60 s)"
for i in $(seq 1 16); do
  sleep 30
  C=$(aws sqs get-queue-attributes --region $REGION --queue-url $DLQ --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages --output text)
  echo "  $((i*30))s  DLQ messages=$C"; [ "$C" -ge 1 ] && break
done
echo "items in table (expect 1, a-bad must be absent): $(n)"
aws dynamodb scan --region $REGION --table-name $T --query 'Items[].orderId.S' --output text
echo "== consumer log (results)"
aws logs filter-log-events --region $REGION --log-group-name /aws/lambda/$D-consumer --filter-pattern '"result"' \
  --query 'events[].message' --output text | tr '\t' '\n' | grep -o '{"result.*}' 
echo "TESTS DONE"
