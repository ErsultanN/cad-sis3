#!/usr/bin/env bash
# One-command deploy:  ./deploy.sh [prefix]     (default prefix: sis3)
# A second copy:       ./deploy.sh sis3b
set -euo pipefail
export AWS_PAGER=""
P="${1:-sis3}"; REGION="${AWS_REGION:-us-east-1}"; TAG="${IMAGE_TAG:-v1}"
D="$P-data"; A="$P-app"; cd "$(dirname "$0")"
TAGS="Project=$P Environment=lab Owner=yersultan"   # cost allocation tags (SIS 4): propagate to the resources
LOG="$P-deploy-log.txt"; exec > >(tee -a "$LOG") 2>&1
echo "== $(date -u +%FT%TZ) deploy prefix=$P region=$REGION"

echo "== lint"; command -v cfn-lint >/dev/null && cfn-lint templates/*.yaml || echo "(cfn-lint not installed, skipped)"

VPC=$(aws ec2 describe-vpcs --region $REGION --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)
SUBS=$(aws ec2 describe-subnets --region $REGION --filters Name=vpc-id,Values=$VPC Name=default-for-az,Values=true \
  --query 'sort_by(Subnets,&AvailabilityZone)[0:2].SubnetId' --output text | tr '\t' ',')
echo "vpc=$VPC subnets=$SUBS"

echo "== 1/4 data stack"
aws cloudformation deploy --region $REGION --stack-name $D --template-file templates/data.yaml \
  --capabilities CAPABILITY_IAM --no-fail-on-empty-changeset --tags $TAGS

echo "== 2/4 app stack (DesiredCount=0, image not pushed yet)"
aws cloudformation deploy --region $REGION --stack-name $A --template-file templates/app.yaml \
  --capabilities CAPABILITY_IAM --no-fail-on-empty-changeset \
  --tags $TAGS --parameter-overrides DataStackName=$D VpcId=$VPC SubnetIds=$SUBS ImageTag=$TAG DesiredCount=0

REPO=$(aws cloudformation describe-stacks --region $REGION --stack-name $A --query "Stacks[0].Outputs[?OutputKey=='RepoUri'].OutputValue" --output text)
echo "== 3/4 build and push $REPO:$TAG"
aws ecr get-login-password --region $REGION | docker login --username AWS --password-stdin "${REPO%%/*}"
if aws ecr describe-images --region $REGION --repository-name "${REPO#*/}" --image-ids imageTag=$TAG >/dev/null 2>&1; then
  echo "tag $TAG already exists (immutable) - skip push"
else
  docker build -t "$REPO:$TAG" app/ && docker push "$REPO:$TAG"
fi

echo "== 4/4 app stack (DesiredCount=2)"
aws cloudformation deploy --region $REGION --stack-name $A --template-file templates/app.yaml \
  --capabilities CAPABILITY_IAM --no-fail-on-empty-changeset \
  --tags $TAGS --parameter-overrides DataStackName=$D VpcId=$VPC SubnetIds=$SUBS ImageTag=$TAG DesiredCount=2

out(){ aws cloudformation describe-stacks --region $REGION --stack-name $1 --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue" --output text; }
CL=$(out $A ClusterName); SV=$(out $A ServiceName); URL=$(out $A AlbUrl)
aws ecs wait services-stable --region $REGION --cluster $CL --services $SV
echo "== service: $(aws ecs describe-services --region $REGION --cluster $CL --services $SV --query 'services[0].[desiredCount,runningCount]' --output text)"
for i in 1 2 3 4 5 6; do curl -fsS "$URL" && break || sleep 10; done
echo "URL=$URL"; echo "ALL DONE ($P)"
