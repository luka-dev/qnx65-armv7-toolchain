variable "IMAGE" {
  default = "qnx65-armv7-toolchain"
}

group "default" {
  targets = ["latest", "c85", "qemu"]
}

group "all" {
  targets = ["latest", "c15", "go", "rust", "c85", "qemu"]
}

target "c15" {
  dockerfile = "Dockerfile"
  platforms  = ["linux/amd64"]
  target     = "base-env"
  tags       = ["${IMAGE}:15"]
}

target "go" {
  dockerfile = "Dockerfile"
  platforms  = ["linux/amd64"]
  target     = "with-go"
  tags       = ["${IMAGE}:go"]
}

target "rust" {
  dockerfile = "Dockerfile"
  platforms  = ["linux/amd64"]
  target     = "with-rust"
  tags       = ["${IMAGE}:rust"]
}

target "latest" {
  dockerfile = "Dockerfile"
  platforms  = ["linux/amd64"]
  target     = "full"
  tags       = ["${IMAGE}:latest"]
}

target "c85" {
  dockerfile = "Dockerfile"
  platforms  = ["linux/amd64"]
  target     = "env-8.5"
  tags       = ["${IMAGE}:8.5"]
}

target "qemu" {
  dockerfile = "Dockerfile"
  platforms  = ["linux/amd64"]
  target     = "qemu-runner"
  tags       = ["${IMAGE}:qemu"]
}
