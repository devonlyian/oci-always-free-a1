# oracle-a1

이 브랜치는 `A1 전용 운영 브랜치`다.

초기 생성용 `E2.1.Micro` 컨트롤러와 A1 자동 재시도 워커는 제거했고, 이미 떠 있는 `VM.Standard.A1.Flex` 인스턴스를 조회하고 운영하는 용도만 남겼다.

중요:

- 이 브랜치에서는 `bootstrap_controller.sh`를 실행해도 E2 컨트롤러가 다시 생성되지 않는다.
- `provision_a1_instance.sh`도 새 A1을 만들지 않는다.
- 기존 자동 확보 구조가 필요하면 `main` 브랜치를 사용해야 한다.

## 이 브랜치에서 되는 일

- 기존 A1 인스턴스 상태 확인
- 공인 IP 확인
- SSH 접속 명령 확인
- 기존 Terraform state에서 예전 리소스 정의 분리

## 이 브랜치에서 하지 않는 일

- E2 컨트롤러 생성
- A1 생성 재시도
- Instance Principal 기반 자동 런처 운영

## 빠른 시작

### 1. 환경 파일 준비

```bash
cp .env.example .env
```

### 2. `.env` 확인

최소 항목:

- `OCI_PROFILE`
- `OCI_REGION`
- `TENANCY_OCID` 또는 `~/.oci/config`의 tenancy 값
- `COMPARTMENT_OCID`
- `INSTANCE_NAME`
- `SSH_PRIVATE_KEY_PATH`

예시:

```bash
OCI_PROFILE=DEFAULT
OCI_REGION=ap-osaka-1
TENANCY_OCID=
COMPARTMENT_OCID=
INSTANCE_NAME=ian-instance
SSH_PRIVATE_KEY_PATH="$HOME/.ssh/oracle_a1"
```

설명:

- `INSTANCE_NAME`
  - 조회 대상 A1 인스턴스 이름
- `COMPARTMENT_OCID`
  - 비워두면 tenancy root compartment 기준으로 조회
- `SSH_PRIVATE_KEY_PATH`
  - 출력되는 SSH 명령에만 사용

### 3. A1 상태 확인

```bash
bash scripts/a1_status.sh
```

출력 항목:

- 인스턴스 이름
- 인스턴스 ID
- 상태
- shape
- OCPU
- 메모리
- 리전
- AD
- 공인 IP
- SSH 명령

### 4. SSH 접속

`scripts/a1_status.sh`가 출력한 명령을 그대로 사용하면 된다.

예:

```bash
ssh -i ~/.ssh/oracle_a1 ubuntu@<A1_PUBLIC_IP>
```

## 비활성화된 스크립트

아래 스크립트는 안전장치로 남겨뒀고, 실행하면 실패한다.

- [bootstrap_controller.sh](/Users/ian-mac/.config/superpowers/worktrees/oracle-a1-auto/feat-a1-only-ops/scripts/bootstrap_controller.sh)
- [provision_a1_instance.sh](/Users/ian-mac/.config/superpowers/worktrees/oracle-a1-auto/feat-a1-only-ops/scripts/provision_a1_instance.sh)

둘 다 `A1 전용 운영 브랜치`라는 안내만 출력하고 종료한다.

## Terraform 범위

이 브랜치의 Terraform은 기존 리소스를 새로 관리하지 않는다.

- `removed` 블록만 남겨뒀다.
- 목적은 예전 Terraform state에 남아 있는 리소스 주소를 안전하게 분리하는 것이다.
- HashiCorp 문서 기준 `removed { lifecycle { destroy = false } }`는 실제 리소스를 삭제하지 않고 state에서만 제거한다.

이 브랜치에서 기대하는 동작:

- `terraform apply`를 해도 E2 컨트롤러를 다시 만들지 않음
- 기존 VCN/Subnet/IGW/Route Table/Security List도 새로 만들지 않음
- 예전 state가 있으면 Terraform 관리 대상에서만 빠짐

주의:

- 이 동작은 Terraform `1.7+`의 `removed` 블록 기준이다.
- 오래된 로컬 state가 남아 있다면 처음 한 번 `terraform apply`를 해서 state를 정리할 수 있다.
- 이 브랜치는 인프라 배포 브랜치가 아니라 운영 브랜치다.

## 운영 확인 명령

문법 확인:

```bash
bash -n scripts/bootstrap_controller.sh
bash -n scripts/provision_a1_instance.sh
bash -n scripts/a1_status.sh
```

운영용 테스트:

```bash
bash tests/a1_only_ops_test.sh
```

Terraform 검증:

```bash
terraform -chdir=terraform validate
```

## 파일 설명

- [a1_status.sh](/Users/ian-mac/.config/superpowers/worktrees/oracle-a1-auto/feat-a1-only-ops/scripts/a1_status.sh)
  - 기존 A1 인스턴스 조회
  - 공인 IP와 SSH 명령 출력

- [main.tf](/Users/ian-mac/.config/superpowers/worktrees/oracle-a1-auto/feat-a1-only-ops/terraform/main.tf)
  - 기존 Terraform 리소스를 `destroy = false`로 state에서 분리

- [.env.example](/Users/ian-mac/.config/superpowers/worktrees/oracle-a1-auto/feat-a1-only-ops/.env.example)
  - 운영용 예시 환경 변수

## 보안 주의

- 개인키는 절대 공유하지 않는다.
- 이 브랜치도 `~/.oci/config`와 API signing key가 있어야 OCI 조회가 된다.
- `.env`는 개인 환경값이므로 레포에 올리지 않는다.
