terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket         = "shopops-tfstate-fay13"
    key            = "shopops/terraform.tfstate"
    region         = "us-east-1"
    dynamodb_table = "shopops-tflock"
    encrypt        = true
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Project     = "ShopOps"
      ManagedBy   = "Terraform"
      Environment = "LearnerLab"
    }
  }
}

# 1. Existing Learner Lab IAM Role (no iam:CreateRole required)
data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

# 2. VPC & Public Networking (No NAT Gateway to save ~$35/month)
resource "aws_vpc" "shopops" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "shopops-vpc"
  }
}

resource "aws_internet_gateway" "shopops" {
  vpc_id = aws_vpc.shopops.id

  tags = {
    Name = "shopops-igw"
  }
}

locals {
  azs          = ["us-east-1a", "us-east-1b"]
  public_cidrs = ["10.0.1.0/24", "10.0.2.0/24"]
}

resource "aws_subnet" "public" {
  count                   = 2
  vpc_id                  = aws_vpc.shopops.id
  cidr_block              = local.public_cidrs[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name                                = "shopops-public-${count.index + 1}"
    "kubernetes.io/role/elb"            = "1"
    "kubernetes.io/cluster/eks-shopops" = "shared"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.shopops.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.shopops.id
  }

  tags = {
    Name = "shopops-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# 3. Container Registry (ECR)
resource "aws_ecr_repository" "ui" {
  name         = "retail-ui"
  force_delete = true
}

# 4. Managed NoSQL Tables (DynamoDB On-Demand)
resource "aws_dynamodb_table" "carts" {
  name         = "shopops-carts"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }

  attribute {
    name = "customerId"
    type = "S"
  }

  global_secondary_index {
    name            = "idx_global_customerId"
    hash_key        = "customerId"
    projection_type = "ALL"
  }
}

resource "aws_dynamodb_table" "incidents" {
  name         = "shopops-incidents"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }
}

# 5. Amazon EKS Cluster & Managed Worker Nodes
resource "aws_eks_cluster" "shopops" {
  name     = "eks-shopops"
  role_arn = data.aws_iam_role.lab_role.arn
  version  = "1.36"

  vpc_config {
    subnet_ids             = aws_subnet.public[*].id
    endpoint_public_access = true
  }
}

resource "aws_eks_node_group" "workers" {
  cluster_name    = aws_eks_cluster.shopops.name
  node_group_name = "shopops-workers"
  node_role_arn   = data.aws_iam_role.lab_role.arn
  subnet_ids      = aws_subnet.public[*].id
  instance_types  = ["t3.medium"]

  launch_template {
    id      = aws_launch_template.eks_nodes.id
    version = aws_launch_template.eks_nodes.latest_version
  }

  scaling_config {
    desired_size = 2
    max_size     = 3
    min_size     = 1
  }
}

# 6. EBS CSI Driver Add-on (for Prometheus & Grafana gp3 volumes)
resource "aws_eks_addon" "ebs_csi" {
  cluster_name                = aws_eks_cluster.shopops.name
  addon_name                  = "aws-ebs-csi-driver"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.workers]
}

# 7. Useful Outputs
output "eks_cluster_name" {
  value = aws_eks_cluster.shopops.name
}

output "ecr_ui_repository_url" {
  value = aws_ecr_repository.ui.repository_url
}

output "vpc_id" {
  value = aws_vpc.shopops.id
}


resource "aws_launch_template" "eks_nodes" {
  name_prefix = "shopops-eks-nodes-"

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }
}
