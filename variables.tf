# Every value used by main.tf / outputs.tf is declared here with a default.
# Override any of them in terraform.tfvars.

# --- General ---
variable "aws_profile" {
  description = "AWS CLI profile used by Terraform and the helper scripts (e.g. an SSO/STS profile). null = default credential chain."
  type        = string
  default     = "ntegra-sb-sso-adm"
}

variable "region" {
  description = "AWS region for the sandbox."
  type        = string
  default     = "eu-west-2"
}

variable "availability_zone" {
  description = "Availability zone for the subnet, pinned explicitly. Must belong to var.region."
  type        = string
  default     = "eu-west-2a"
}

# --- Tagging ---
variable "tags" {
  description = "Tags applied to every taggable resource (provider default_tags) and to the root volume."
  type        = map(string)
  default = {
    ManagedBy = "Terraform"
    Who       = "nebumathews"
    What      = "LabWork"
    Team      = "Platforms"
    Project   = "C4ISR"
  }
}

variable "aws_nuke" {
  description = "Value of the AwsNuke tag added to every resource (a string, e.g. \"false\" = protected from aws-nuke)."
  type        = string
  default     = "false"
}

# --- Naming ---
variable "name_prefix" {
  description = "Prefix (e.g. your initials) added to every resource name and Name tag. Empty string = no prefix."
  type        = string
  default     = "nm"
}

variable "names" {
  description = "Name tags and resource names."
  type = object({
    vpc            = string
    internet_gw    = string
    subnet         = string
    route_table    = string
    security_group = string
    key_pair       = string
    ol9_instance   = string
    ol8_instance   = string
    iam_role       = string
    iam_profile    = string
    bpa_exclusion  = string
  })
  default = {
    vpc            = "lab-vpc"
    internet_gw    = "lab-igw"
    subnet         = "lab-public"
    route_table    = "lab-public-rt"
    security_group = "lab-ec2-ssh"
    key_pair       = "lab-ec2-instance"
    ol9_instance   = "lab-ol9-podman"
    ol8_instance   = "lab-ol8-podman"
    iam_role       = "lab-ec2-ssm-role"
    iam_profile    = "lab-ec2-ssm-profile"
    bpa_exclusion  = "lab-public-subnet-exclusion"
  }
}

variable "descriptions" {
  description = "Descriptions for the security group and its rules."
  type = object({
    security_group    = string
    all_egress        = string
    intra_ssh_ingress = string
  })
  default = {
    security_group    = "No inbound rules; access via SSM Session Manager"
    all_egress        = "All outbound"
    intra_ssh_ingress = "SSH between the lab instances (same security group)"
  }
}

# --- Networking ---
variable "vpc_cidr" {
  description = "CIDR of the lab VPC."
  type        = string
  default     = "10.0.0.0/24"
}

variable "subnet_cidr" {
  description = "CIDR of the public subnet."
  type        = string
  default     = "10.0.0.0/25"
}

variable "map_public_ip_on_launch" {
  description = "Assign a public IP by default to instances launched in the subnet. Instances opt in individually via associate_public_ip_address."
  type        = bool
  default     = false
}

variable "enable_dns_hostnames" {
  description = "Enable DNS hostnames in the VPC."
  type        = bool
  default     = true
}

variable "internet_cidr" {
  description = "CIDR representing the whole internet (default route and egress)."
  type        = string
  default     = "0.0.0.0/0"
}

# --- Access ---
variable "egress_from_port" {
  description = "Egress rule from_port."
  type        = number
  default     = 0
}

variable "egress_to_port" {
  description = "Egress rule to_port."
  type        = number
  default     = 0
}

variable "egress_protocol" {
  description = "Egress rule protocol (-1 = all)."
  type        = string
  default     = "-1"
}

# --- Keys ---
variable "public_key_path" {
  description = "Local public key uploaded to AWS, relative to the module. The private key never enters Terraform."
  type        = string
  default     = ".keys/lab-ec2-instance.pub"
}

# --- AMI (Oracle Linux 9) ---
variable "ami_owner_id" {
  description = "AWS account ID that publishes the AMI (Oracle)."
  type        = string
  default     = "131827586825"
}

variable "ol9_ami_name_pattern" {
  description = "Name filter for the Oracle Linux 9 AMI."
  type        = string
  default     = "OL9.*-x86_64-HVM-*"
}

variable "ami_architecture" {
  description = "AMI architecture filter."
  type        = string
  default     = "x86_64"
}

variable "ami_virtualization_type" {
  description = "AMI virtualization type filter."
  type        = string
  default     = "hvm"
}

variable "ami_include_deprecated" {
  description = "Include deprecated AMIs in the lookup. Required: Oracle's official OL9 AMIs are marked deprecated and hidden by default."
  type        = bool
  default     = true
}

variable "ami_most_recent" {
  description = "Pick the most recent matching AMI."
  type        = bool
  default     = true
}

# --- Instance ---
variable "instance_type" {
  description = "Smallest practical size for OL9 + one podman container."
  type        = string
  default     = "t3.micro"
}

variable "associate_public_ip_address" {
  description = "Give the instance a public IP."
  type        = bool
  default     = true
}

variable "imds_http_tokens" {
  description = "IMDS token policy (required = IMDSv2 only)."
  type        = string
  default     = "required"
}

variable "root_volume_size" {
  description = "Root volume size in GiB."
  type        = number
  default     = 20
}

variable "root_volume_type" {
  description = "Root volume type."
  type        = string
  default     = "gp3"
}

variable "root_volume_encrypted" {
  description = "Encrypt the root volume."
  type        = bool
  default     = true
}

variable "ebs_optimized" {
  description = "Enable EBS optimization (always on for t3, set explicitly)."
  type        = bool
  default     = true
}

# --- SSM (Session Manager access) ---
variable "ssm_policy_arn" {
  description = "Managed policy that lets the instance register with SSM Session Manager."
  type        = string
  default     = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

variable "ec2_service_principal" {
  description = "Service principal allowed to assume the instance role."
  type        = string
  default     = "ec2.amazonaws.com"
}

variable "ol9_user_data_path" {
  description = "Boot script template (relative to the module) that installs the SSM agent. Rendered with the region."
  type        = string
  default     = "user_data.sh.tftpl"
}

# --- VPC Block Public Access exclusion ---
variable "bpa_exclusion_mode" {
  description = "Internet gateway exclusion mode for the lab subnet. allow-bidirectional is needed for outbound traffic when the account is in block-ingress mode (allow-egress did not work); inbound is still denied by the security group (no ingress rules)."
  type        = string
  default     = "allow-bidirectional"
}

# --- Instance toggles ---
variable "ol9_enabled" {
  description = "Create the Oracle Linux 9 VM. Set to false to destroy it (its root disk is lost) while keeping the VPC, network and IAM; set back to true to recreate it."
  type        = bool
  default     = true
}

variable "ol8_enabled" {
  description = "Create the Oracle Linux 8 VM. Set to false to destroy it (its root disk is lost) while keeping the VPC, network and IAM; set back to true to recreate it."
  type        = bool
  default     = true
}

# --- Second instance: Oracle Linux 8 ---
variable "ol8_ami_name_pattern" {
  description = "Name filter for the Oracle Linux 8 AMI of the second instance (owner and other filters are shared with the OL9 lookup)."
  type        = string
  default     = "OL8.*-x86_64-HVM-*"
}

variable "ol8_user_data_path" {
  description = "Boot script template for the OL8 instance (relative to the module). Uses a retry loop that works with OL8's older curl."
  type        = string
  default     = "user_data_ol8.sh.tftpl"
}

# --- Access between the lab instances ---
variable "intra_ssh_port" {
  description = "SSH port allowed between instances in the lab security group."
  type        = number
  default     = 22
}

variable "intra_ssh_protocol" {
  description = "Protocol for the SSH rule between lab instances."
  type        = string
  default     = "tcp"
}
