# only 1 env

 backend , frontend, db and all relatedstuff here



 ```bash
# go to app path
cd july-devops/eks-prod-deploymets/apps/3tierapp 

export REGISTRY=879381241087.dkr.ecr.ap-south-1.amazonaws.com
export REGION=ap-south-1

aws ecr get-login-password --region ${REGION} \
  | docker login --username AWS --password-stdin 879381241087.dkr.ecr.ap-south-1.amazonaws.com

cd app/backend
docker build --platform linux/amd64 -t ${REGISTRY}/novbatch26-backend:1.0 .
cd ../frontend
docker build --platform linux/amd64 -t ${REGISTRY}/novbatch26-frontend:1.0 .

docker push ${REGISTRY}/novbatch26-backend:1.0
docker push ${REGISTRY}/novbatch26-frontend:1.0


echo ${REGISTRY}/novbatch26-backend:1.0
echo ${REGISTRY}/novbatch26-frontend:1.0
 ```