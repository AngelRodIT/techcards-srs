# EC2 pilot runtime. The instance has no inbound rules: Cloudflare Tunnel and
# Session Manager are both outbound connections.

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

resource "aws_internet_gateway" "pilot" {
  vpc_id = aws_vpc.pilot.id
}

resource "aws_subnet" "runtime" {
  vpc_id                  = aws_vpc.pilot.id
  availability_zone       = var.database_azs[0]
  cidr_block              = cidrsubnet(aws_vpc.pilot.cidr_block, 8, 10)
  map_public_ip_on_launch = false
}

resource "aws_route_table" "runtime" {
  vpc_id = aws_vpc.pilot.id
}

resource "aws_route" "runtime_egress" {
  route_table_id         = aws_route_table.runtime.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.pilot.id
}

resource "aws_route_table_association" "runtime" {
  subnet_id      = aws_subnet.runtime.id
  route_table_id = aws_route_table.runtime.id
}

resource "aws_security_group" "runtime" {
  name        = "${var.name}-runtime"
  description = "Outbound-only pilot instance"
  vpc_id      = aws_vpc.pilot.id
}

resource "aws_vpc_security_group_egress_rule" "runtime" {
  for_each = {
    https       = { protocol = "tcp", port = 443 }
    tunnel_quic = { protocol = "udp", port = 7844 }
    tunnel_http = { protocol = "tcp", port = 7844 }
  }

  security_group_id = aws_security_group.runtime.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = each.value.protocol
  from_port         = each.value.port
  to_port           = each.value.port
}

resource "aws_instance" "pilot" {
  ami                         = data.aws_ssm_parameter.al2023.value
  instance_type               = "t4g.small"
  subnet_id                   = aws_subnet.runtime.id
  associate_public_ip_address = true
  iam_instance_profile        = aws_iam_instance_profile.runtime.name

  # The existing "api" group is what PostgreSQL trusts.
  vpc_security_group_ids = [
    aws_security_group.runtime.id,
    aws_security_group.task["api"].id,
  ]

  user_data = templatefile("${path.module}/stack/user_data.sh.tftpl", {
    compose_version = var.compose_version
    compose_sha256  = var.compose_sha256
  })
  user_data_replace_on_change = true

  # Standard credits throttle instead of billing for surplus CPU.
  credit_specification {
    cpu_credits = "standard"
  }

  # A hop limit of 1 keeps instance credentials out of reach of the containers.
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 16
    encrypted   = true
  }

  tags = { Name = var.name }

  # A new AMI release must not replace the instance during an unrelated apply.
  lifecycle {
    ignore_changes = [ami]
  }

  depends_on = [aws_route.runtime_egress]
}

resource "aws_ecr_repository" "api" {
  name                 = var.name
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "api" {
  repository = aws_ecr_repository.api.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the ten most recent images for rollback"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/techcards/${var.name}"
  retention_in_days = 30
}
