#!/usr/bin/env bash
# Practice 8 step 6: monthly cost budget 5 USD with alerts at 50 % and 100 % (actual spend).   ./budget.sh you@example.com
set -uo pipefail
export AWS_PAGER=""
EMAIL="${1:?usage: ./budget.sh you@example.com}"; ACCT=$(aws sts get-caller-identity --query Account --output text)
cat > /tmp/budget.json <<JSON
{"BudgetName":"sis3-monthly","BudgetLimit":{"Amount":"5","Unit":"USD"},"TimeUnit":"MONTHLY","BudgetType":"COST"}
JSON
cat > /tmp/notif.json <<JSON
[{"Notification":{"NotificationType":"ACTUAL","ComparisonOperator":"GREATER_THAN","Threshold":50,"ThresholdType":"PERCENTAGE"},"Subscribers":[{"SubscriptionType":"EMAIL","Address":"$EMAIL"}]},
 {"Notification":{"NotificationType":"ACTUAL","ComparisonOperator":"GREATER_THAN","Threshold":100,"ThresholdType":"PERCENTAGE"},"Subscribers":[{"SubscriptionType":"EMAIL","Address":"$EMAIL"}]}]
JSON
aws budgets create-budget --account-id $ACCT --budget file:///tmp/budget.json --notifications-with-subscribers file:///tmp/notif.json && echo "budget created"
aws budgets describe-budget --account-id $ACCT --budget-name sis3-monthly --query 'Budget.[BudgetName,BudgetLimit.Amount,BudgetLimit.Unit]' --output text
aws budgets describe-notifications-for-budget --account-id $ACCT --budget-name sis3-monthly --query 'Notifications[].[ComparisonOperator,Threshold,ThresholdType]' --output text
echo "BUDGET DONE"
