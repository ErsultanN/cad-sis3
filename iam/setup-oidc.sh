#!/usr/bin/env bash
# One-time setup in YOUR AWS account (run in CloudShell): GitHub OIDC provider + deploy role. No access keys are created.
set -uo pipefail
export AWS_PAGER=""
ACCT=$(aws sts get-caller-identity --query Account --output text)
[ "$ACCT" = "023175885282" ] || { echo "wrong account: $ACCT"; exit 1; }
ROLE=gha-deploy-sis3
cat > /tmp/trust.json <<'JSON'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Principal": {
        "Federated": "arn:aws:iam::023175885282:oidc-provider/token.actions.githubusercontent.com"
      },
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": "repo:ErsultanN@156774069/cad-sis3@1475180135:environment:production"
        }
      }
    }
  ]
}
JSON
cat > /tmp/perm.json <<'JSON'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "DeployAppStack",
      "Effect": "Allow",
      "Action": [
        "cloudformation:CreateChangeSet", "cloudformation:DescribeChangeSet", "cloudformation:ExecuteChangeSet",
        "cloudformation:DeleteChangeSet", "cloudformation:DescribeStacks", "cloudformation:DescribeStackEvents",
        "cloudformation:GetTemplate", "cloudformation:GetTemplateSummary"
      ],
      "Resource": "arn:aws:cloudformation:us-east-1:023175885282:stack/sis3-app/*"
    },
    {
      "Sid": "EcrToken",
      "Effect": "Allow",
      "Action": "ecr:GetAuthorizationToken",
      "Resource": "*"
    },
    {
      "Sid": "EcrPushOneRepoFamily",
      "Effect": "Allow",
      "Action": [
        "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
        "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:DescribeImages", "ecr:DescribeRepositories"
      ],
      "Resource": "arn:aws:ecr:us-east-1:023175885282:repository/sis3-app-repo-*"
    },
    {
      "Sid": "EcsTaskDefinitions",
      "Effect": "Allow",
      "Action": [
        "ecs:RegisterTaskDefinition", "ecs:DeregisterTaskDefinition", "ecs:DeleteTaskDefinitions",
        "ecs:DescribeTaskDefinition", "ecs:ListTaskDefinitions"
      ],
      "Resource": "*"
    },
    {
      "Sid": "EcsService",
      "Effect": "Allow",
      "Action": ["ecs:UpdateService", "ecs:DescribeServices", "ecs:DescribeClusters", "ecs:TagResource"],
      "Resource": [
        "arn:aws:ecs:us-east-1:023175885282:service/sis3-app-Cluster-*/*",
        "arn:aws:ecs:us-east-1:023175885282:cluster/sis3-app-Cluster-*"
      ]
    },
    {
      "Sid": "PassOnlyTheTwoTaskRoles",
      "Effect": "Allow",
      "Action": "iam:PassRole",
      "Resource": [
        "arn:aws:iam::023175885282:role/sis3-app-ExecutionRole-*",
        "arn:aws:iam::023175885282:role/sis3-app-TaskRole-*"
      ],
      "Condition": {"StringEquals": {"iam:PassedToService": "ecs-tasks.amazonaws.com"}}
    },
    {
      "Sid": "ReadOnlyLookups",
      "Effect": "Allow",
      "Action": [
        "ec2:DescribeVpcs", "ec2:DescribeSubnets", "ec2:DescribeSecurityGroups",
        "elasticloadbalancing:DescribeLoadBalancers", "elasticloadbalancing:DescribeTargetGroups",
        "elasticloadbalancing:DescribeListeners", "elasticloadbalancing:DescribeTargetHealth",
        "logs:DescribeLogGroups"
      ],
      "Resource": "*"
    }
  ]
}
JSON
echo "== OIDC provider"
aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com --client-id-list sts.amazonaws.com 2>&1 | tail -2
aws iam list-open-id-connect-providers --query 'OpenIDConnectProviderList[].Arn' --output text
echo "== role $ROLE"
if aws iam get-role --role-name $ROLE >/dev/null 2>&1; then
  aws iam update-assume-role-policy --role-name $ROLE --policy-document file:///tmp/trust.json && echo "trust policy updated"
else
  aws iam create-role --role-name $ROLE --assume-role-policy-document file:///tmp/trust.json --query Role.Arn --output text
fi
aws iam put-role-policy --role-name $ROLE --policy-name deploy-sis3-app --policy-document file:///tmp/perm.json && echo "permission policy attached"
aws iam get-role --role-name $ROLE --query 'Role.[Arn,AssumeRolePolicyDocument.Statement[0].Condition.StringLike]' --output json
echo "SETUP DONE"
