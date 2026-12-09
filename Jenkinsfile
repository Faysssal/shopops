pipeline {
    agent any

    environment {
        AWS_REGION     = 'us-east-1'
        AWS_ACCOUNT_ID = '762526796989'
        ECR_REGISTRY   = '762526796989.dkr.ecr.us-east-1.amazonaws.com'
        ECR_REPO       = '762526796989.dkr.ecr.us-east-1.amazonaws.com/retail-ui'
        EKS_CLUSTER    = 'eks-shopops'
    }

    stages {
        stage('Build Docker Image') {
            steps {
                sh '''
                    set -e
                    docker build -t "${ECR_REPO}:v${BUILD_NUMBER}" -t "${ECR_REPO}:latest" ./app-ui
                '''
            }
        }

        stage('Trivy Security Scan') {
            steps {
                sh '''
                    set -e
                    trivy image --severity HIGH,CRITICAL --exit-code 0 --no-progress "${ECR_REPO}:v${BUILD_NUMBER}" | tee trivy-report.txt
                '''
            }
        }

        stage('Push to Amazon ECR') {
            steps {
                sh '''
                    set -e
                    aws ecr get-login-password --region "${AWS_REGION}" | docker login --username AWS --password-stdin "${ECR_REGISTRY}"
                    docker push "${ECR_REPO}:v${BUILD_NUMBER}"
                    docker push "${ECR_REPO}:latest"
                '''
            }
        }

        stage('Deploy to EKS') {
            steps {
                sh '''
                    set -e
                    aws eks update-kubeconfig --name "${EKS_CLUSTER}" --region "${AWS_REGION}"
                    CONTAINER_NAME=$(kubectl get deploy ui -n retail -o jsonpath='{.spec.template.spec.containers[0].name}')
                    kubectl set image deployment/ui "${CONTAINER_NAME}=${ECR_REPO}:v${BUILD_NUMBER}" -n retail
                    kubectl rollout status deployment/ui -n retail --timeout=180s
                    kubectl get deploy ui -n retail -o wide
                '''
            }
        }
    }

    post {
        always {
            archiveArtifacts artifacts: 'trivy-report.txt', allowEmptyArchive: true
            sh 'docker image prune -f || true'
        }
    }
}
