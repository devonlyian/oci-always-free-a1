# oracle-a1

OCI Always Free 환경에서 `VM.Standard.A1.Flex` 인스턴스를 자동으로 확보하려는 용도의 구성이다. 로컬 맥북에서 계속 재시도하지 않고, 먼저 Always Free `VM.Standard.E2.1.Micro` 컨트롤러를 만든 뒤 그 안에서 A1 생성 재시도 루프를 돌린다.

핵심 구조는 단순하다.

- Terraform이 네트워크와 E2 컨트롤러를 만든다.
- 컨트롤러가 `Instance Principal` 권한으로 OCI API를 호출한다.
- 컨트롤러 내부 서비스가 A1 생성을 반복 시도한다.
- A1이 성공하면 같은 네트워크의 public subnet에 붙는다.

## 무엇이 생성되나

Terraform이 만드는 리소스:

- VCN
- Public Subnet
- Internet Gateway
- Route Table
- Security List
- E2 컨트롤러 인스턴스
- Dynamic Group
- IAM Policy

컨트롤러 내부에서 생성 또는 실행되는 것:

- `oci-cli`
- `jq`
- `a1-provisioner.service`
- A1 생성 재시도 워커

## 이름 규칙

기본값 기준:

- 리소스 prefix: `a1`
- E2 컨트롤러 이름: `a1-controller`
- A1 인스턴스 이름: `a1-instance`

네트워크 이름은 `RESOURCE_PREFIX`를 기준으로 파생된다.

- VCN: `<RESOURCE_PREFIX>-vcn`
- Public Subnet: `<RESOURCE_PREFIX>-public-subnet`
- Internet Gateway: `<RESOURCE_PREFIX>-igw`
- Route Table: `<RESOURCE_PREFIX>-public-rt`
- Security List: `<RESOURCE_PREFIX>-public-sl`
- Dynamic Group: `<RESOURCE_PREFIX>-controller-dg`
- IAM Policy: `<RESOURCE_PREFIX>-controller-policy`

중요:

- `CONTROLLER_INSTANCE_NAME`은 E2 이름이다.
- `INSTANCE_NAME`은 A1 이름이다.
- 둘은 서로 다른 값이다.

## 동작 방식

실행 순서:

1. 로컬에서 `bootstrap_controller.sh`를 실행한다.
2. 이 스크립트가 Terraform으로 네트워크와 E2 컨트롤러를 만든다.
3. E2 컨트롤러 부팅 후 `cloud-init`이 `oci-cli`와 systemd 서비스를 설치한다.
4. `a1-provisioner.service`가 올라온다.
5. 이 서비스가 `Canonical Ubuntu 24.04 Minimal aarch64` 이미지로 `VM.Standard.A1.Flex` 생성을 반복 시도한다.
6. 성공하면 공인 IP와 SSH 접속 명령이 로그에 남는다.

네트워크 재사용 방식:

- E2와 A1은 같은 VCN을 쓴다.
- A1은 이미 Terraform이 만든 public subnet에 붙는다.
- 즉 A1을 만들 때 VCN이나 subnet을 새로 만들지 않는다.

## 사전 조건

처음 실행하기 전에 아래를 모두 준비해야 한다.

요약 체크리스트:

- 로컬 맥에서 `oci` 설치 및 `oci setup config` 완료
- OCI 콘솔에 API signing public key 업로드 완료
- `terraform`, `jq` 설치
- SSH 공개키 준비: 기본값은 `~/.ssh/oracle_a1.pub`

이 네 가지는 각각 아래 의미다.

- `oci 설치 및 oci setup config 완료`
  - 로컬 Mac에서 OCI API를 호출할 수 있어야 한다는 뜻이다.
  - `oci setup config`가 끝나면 보통 `~/.oci/config`와 API signing private key/public key가 생성된다.
  - 최소한 `oci --version`과 `oci iam region-subscription list`가 성공해야 한다.

- `OCI 콘솔에 API signing public key 업로드 완료`
  - `oci setup config`는 로컬 파일만 만든다.
  - 실제 인증이 되려면 생성된 public key를 OCI 콘솔의 `User settings > API Keys`에 업로드해야 한다.
  - 이걸 안 하면 OCI CLI가 `401 NotAuthenticated`로 실패한다.

- `terraform, jq 설치`
  - `terraform`은 네트워크, E2 컨트롤러, IAM 리소스를 만든다.
  - `jq`는 OCI CLI JSON 응답에서 subnet id, image id, public ip 같은 값을 파싱할 때 쓴다.
  - 둘 중 하나라도 없으면 bootstrap 스크립트가 중간에 멈춘다.

- `SSH 공개키 준비`
  - 이 키는 서버 접속용이다. OCI API key와 다른 키다.
  - 기본 경로는 `~/.ssh/oracle_a1.pub`이며, 컨트롤러와 A1 둘 다 이 공개키를 등록한다.
  - 실제 접속할 때는 짝이 되는 개인키 `~/.ssh/oracle_a1`를 써야 한다.

### 1. OCI 계정과 홈 리전 확인

필수:

- Oracle Cloud 계정
- Always Free 사용 가능한 tenancy
- 홈 리전 확인

확인 위치:

- OCI 콘솔 우측 상단 프로필
- `Tenancy details`
- `Home Region` 확인

주의:

- Always Free A1은 tenancy의 home region에서 쓰는 것이 안전하다.
- `.env.example`의 `OCI_REGION=us-ashburn-1`은 단지 예시값이다.
- 실제 실행 시에는 보통 네 tenancy home region으로 바꿔야 한다.

### 2. OCI API 인증 준비

로컬에서 Terraform과 OCI CLI가 OCI API를 호출할 수 있어야 한다.

필수 값:

- `user OCID`
- `tenancy OCID`
- `region`
- API signing key

설치 예시:

```bash
brew update
brew install oci-cli
oci --version
```

초기 설정:

```bash
oci setup config
```

설정 과정에서 필요한 값:

- `user OCID`
- `tenancy OCID`
- `region`
- API key 저장 경로

보통 region에는 tenancy의 home region을 넣는다.

설정 후 해야 하는 일:

- 생성된 public key를 OCI 콘솔의 `User settings > API Keys`에 업로드

설정 검증:

```bash
oci iam region-subscription list
```

이 명령이 성공해야 다음 단계로 넘어갈 수 있다.

추가로 확인하면 좋은 파일:

```bash
cat ~/.oci/config
```

이 파일에 최소 아래 항목이 있어야 한다.

- `user`
- `fingerprint`
- `key_file`
- `tenancy`
- `region`

### 3. SSH 키 준비

이 키는 Ubuntu 서버 접속용이다. API key와는 별개다.

예시:

```bash
mkdir -p ~/.ssh
ssh-keygen -t ed25519 -f ~/.ssh/oracle_a1 -C "oracle-a1"
```

생성 파일:

- 개인키: `~/.ssh/oracle_a1`
- 공개키: `~/.ssh/oracle_a1.pub`

기본 설정은 이 경로를 기준으로 되어 있다. 다른 이름을 쓰면 `.env`에서 경로를 바꿔야 한다.

확인 예시:

```bash
ls -l ~/.ssh/oracle_a1 ~/.ssh/oracle_a1.pub
```

주의:

- `.pub`는 서버에 등록되는 공개키
- 확장자 없는 파일은 접속할 때 쓰는 개인키
- 개인키는 절대 공유하면 안 된다

### 4. 로컬 도구 설치

필수 명령:

- `terraform`
- `oci`
- `jq`

macOS 예시:

```bash
brew install hashicorp/tap/terraform
brew install jq
```

확인:

```bash
terraform version
oci --version
jq --version
```

추가로 이 프로젝트 루트에서 아래가 모두 동작하면 로컬 준비는 거의 끝난 상태다.

```bash
terraform -chdir=terraform validate
bash -n scripts/bootstrap_controller.sh
bash -n scripts/provision_a1_instance.sh
```

### 5. OCI 권한 조건

이 프로젝트는 컨트롤러가 `Instance Principal`로 A1을 생성한다. 그래서 아래 권한이 필요하다.

- E2 컨트롤러를 만들 수 있어야 함
- VCN/Subnet/IGW/Route Table/Security List를 만들 수 있어야 함
- Dynamic Group과 Policy를 tenancy 범위에서 만들 수 있어야 함

즉 보통 root compartment에서 작업하거나, 그에 준하는 권한이 필요하다.

### 6. Always Free 한도 이해

기준:

- A1 총 한도: `4 OCPU / 24 GB RAM`
- E2 Micro: Always Free 별도 한도
- 부트 볼륨 포함 블록 스토리지 총합: `200 GB`

현재 기본 설정:

- E2 컨트롤러 부트 볼륨: `50 GB`
- A1 부트 볼륨: `50 GB`
- A1 목표 스펙: `4 OCPU / 24 GB`

## 빠른 시작

### 1. 환경 파일 준비

```bash
cp .env.example .env
```

### 2. `.env` 수정

최소 확인 항목:

- `OCI_REGION`
- `TENANCY_OCID`
- `COMPARTMENT_OCID`
- `SSH_PUBLIC_KEY_PATH`
- `SSH_PRIVATE_KEY_PATH`
- `INSTANCE_NAME`
- `CONTROLLER_INSTANCE_NAME`

기본 예시:

```bash
OCI_PROFILE=DEFAULT
OCI_REGION=us-ashburn-1
TENANCY_OCID=
COMPARTMENT_OCID=
RESOURCE_PREFIX=a1
CONTROLLER_INSTANCE_NAME=a1-controller
INSTANCE_NAME=a1-instance
SSH_PUBLIC_KEY_PATH="$HOME/.ssh/oracle_a1.pub"
SSH_PRIVATE_KEY_PATH="$HOME/.ssh/oracle_a1"
RETRY_DELAY_SECONDS=120
MAX_RETRY_DELAY_SECONDS=120
```

변수 설명:

- `TENANCY_OCID`
  - 비워두면 `~/.oci/config`의 tenancy를 사용
- `COMPARTMENT_OCID`
  - 비워두면 tenancy root compartment를 사용
- `RESOURCE_PREFIX`
  - 네트워크/IAM 이름 prefix
- `CONTROLLER_INSTANCE_NAME`
  - E2 컨트롤러 이름
- `INSTANCE_NAME`
  - A1 생성 대상 이름
- `RETRY_DELAY_SECONDS`
  - 재시도 대기 시간
- `MAX_RETRY_DELAY_SECONDS`
  - 최대 대기 시간
  - 현재 스크립트는 고정 간격처럼 쓰도록 같은 값으로 두는 편이 맞다
- `OCI_CONNECTION_TIMEOUT`, `OCI_READ_TIMEOUT`
  - OCI API 타임아웃 조정

### 3. 실행

```bash
chmod +x scripts/bootstrap_controller.sh
chmod +x scripts/provision_a1_instance.sh
./scripts/bootstrap_controller.sh
```

성공하면 출력되는 내용:

- 컨트롤러 인스턴스 ID
- 컨트롤러 이름
- 컨트롤러 공인 IP
- SSH 접속 명령
- 로그 확인 명령

## 실행 후 확인

컨트롤러 접속:

```bash
ssh -i ~/.ssh/oracle_a1 ubuntu@<CONTROLLER_PUBLIC_IP>
```

cloud-init 상태 확인:

```bash
cloud-init status
```

서비스 상태 확인:

```bash
sudo systemctl status a1-provisioner.service
```

실시간 로그 확인:

```bash
sudo journalctl -u a1-provisioner.service -f
```

성공 시 로그에 보이는 정보:

- 생성된 A1 instance ID
- 공인 IP
- 접속 명령

예:

```bash
ssh -i ~/.ssh/oracle_a1 ubuntu@<A1_PUBLIC_IP>
```

## 재시도 방식

현재 기본값:

- `RETRY_DELAY_SECONDS=120`
- `MAX_RETRY_DELAY_SECONDS=120`

즉 2분 고정 간격으로 재시도한다.

재시도 대상 오류 예:

- `Out of host capacity`
- `TooManyRequests`
- `InternalError`
- 타임아웃 계열 오류

Availability Domain 처리:

- `AVAILABILITY_DOMAIN`을 직접 지정하면 그 AD만 사용
- 지정하지 않으면 현재 리전의 AD 목록을 조회
- 가능한 AD를 순회하면서 A1 생성 시도

단, 리전에 AD가 하나면 사실상 같은 AD만 계속 시도한다.

## 현재 구조에서 알아둘 점

이 프로젝트는 "E2가 먼저, A1이 나중" 구조다.

- E2 컨트롤러는 Terraform이 만든다.
- A1은 E2 컨트롤러 내부 OCI CLI가 만든다.
- A1은 Terraform이 만든 public subnet을 재사용한다.

즉:

- E2 이름은 `CONTROLLER_INSTANCE_NAME`
- A1 이름은 `INSTANCE_NAME`
- 네트워크 이름은 `RESOURCE_PREFIX` 기반

## 기존 환경이 이미 있을 때

이미 예전 이름으로 만든 리소스가 있다면 주의해야 한다.

예:

- `ian-controller`
- `ian-a1-vcn`
- `ian-a1-public-subnet`

이 상태에서 새 기본값으로 바로 `terraform apply`를 하면, Terraform이 이름 차이 때문에 리소스 교체를 계획할 수 있다.

기존 환경을 유지하려면:

- `.env`에 기존 이름을 명시적으로 고정
- 필요하면 `RESOURCE_PREFIX`, `CONTROLLER_INSTANCE_NAME`, `INSTANCE_NAME`를 현재 배포 이름에 맞춤

## 문제 상황별 체크

### `oci iam region-subscription list`가 401

보통 원인:

- API public key를 콘솔에 업로드하지 않음
- 잘못된 사용자에 key를 업로드함
- `~/.oci/config` 값이 틀림

### 컨트롤러는 떴는데 A1이 안 생김

먼저 확인:

```bash
sudo journalctl -u a1-provisioner.service -f
```

흔한 원인:

- `Out of host capacity`
- `TooManyRequests`
- 정책 전파 지연
- 리전에 A1 여유 없음

## 과금과 리전 FAQ

아래 내용은 2026-04-10 기준 Oracle 공식 문서를 바탕으로 정리했다.

### 카드 등록만 하면 바로 돈이 나가나

아니다.

- Oracle Cloud Free Tier 가입 과정에서 카드 등록은 보통 본인확인과 승인 보류 용도다.
- 문서 기준으로 이 보류 금액은 실제 청구가 아니고, 보통 며칠 안에 해제된다.
- Oracle도 "계정을 업그레이드하지 않으면 카드에 청구되지 않는다"고 안내한다.

즉 카드 등록 자체와 실제 과금은 다르게 봐야 한다.

### A1을 만들면 무조건 과금되나

아니다. Always Free 한도 안이면 무료다.

- `VM.Standard.A1.Flex`는 Always Free 대상이다.
- Always Free 한도는 총 `4 OCPU / 24 GB RAM`이다.
- 부트 볼륨과 블록 볼륨 총합 `200 GB`도 같이 맞춰야 한다.

다만 아래 경우에는 과금될 수 있다.

- Always Free 한도 초과
- 홈 리전이 아닌 곳에서 Always Free 대상이 아닌 방식으로 생성
- 추가 스토리지, 백업, 다른 유료 리소스를 함께 사용

### Pay As You Go로 업그레이드하면 A1도 무조건 과금되나

아니다.

- Pay As You Go로 업그레이드해도 Always Free 리소스는 계속 무료로 사용할 수 있다.
- 실제 청구는 Always Free 한도를 넘는 사용량이나 유료 리소스에서 발생한다.

즉 `PAYG = 무조건 과금 시작`은 아니다. 다만 업그레이드 후에는 유료 리소스 생성이 쉬워지므로 설정을 더 조심해야 한다.

### 홈 리전을 바꿔서 A1을 만들 수 있나

안 된다.

- OCI tenancy의 home region은 가입 시 정해진다.
- tenancy가 만들어진 뒤에는 home region을 변경할 수 없다.
- Always Free compute는 home region에서 만드는 것이 기준이다.

즉 현재 home region에 A1 여유가 없다고 해서, 기존 tenancy의 home region 자체를 다른 리전으로 바꾸는 방식은 쓸 수 없다.

### Pay As You Go 업그레이드 후 다른 리전에 만들면 무료인가

보통 그렇게 보면 안 된다.

- PAYG 업그레이드 후 다른 리전을 추가로 구독해서 그 리전에 리소스를 만들 수는 있다.
- 하지만 Always Free A1은 home region 기준으로 봐야 한다.
- 따라서 다른 리전에 만든 A1은 무료 보장이 없고, 유료 리소스로 처리될 가능성을 전제로 생각하는 편이 안전하다.

### `Out of host capacity`가 뜨면 Pay As You Go로 업그레이드하면 바로 해결되나

보장되지는 않는다.

- Oracle 문서에서 이 오류는 Always Free shape의 일시적인 호스트 용량 부족으로 설명된다.
- 문서가 안내하는 대응은 다음과 같다.
  - 다른 Availability Domain에서 재시도
  - 잠시 기다렸다가 재시도
  - Pay As You Go 또는 다른 유료 계정으로 업그레이드

중요한 점:

- PAYG 업그레이드는 생성 성공 확률을 높일 수는 있다.
- 하지만 같은 리전과 같은 shape에 실제 물리 용량이 없으면 여전히 실패할 수 있다.
- 즉 `PAYG 업그레이드 = 즉시 생성 보장`으로 이해하면 안 된다.

실무적으로는 아래 순서가 안전하다.

1. 다른 AD에서 재시도
2. 더 작은 A1 스펙으로 재시도
3. 시간대를 바꿔 재시도
4. 그래도 막히면 PAYG 업그레이드 후 다시 시도
5. 그래도 안 되면 해당 리전의 A1 capacity 자체가 부족한 상황으로 본다

### SSH 접속이 안 됨

확인:

- public IP가 붙었는지
- `SSH_PUBLIC_KEY_PATH`가 올바른지
- 실제 접속할 때 같은 개인키를 쓰는지
- 보안 규칙에 22번 포트가 열려 있는지

## 파일 설명

- [bootstrap_controller.sh](/Users/ian-mac/ian/dev/project/ian/oracle-a1-auto/scripts/bootstrap_controller.sh)
  - Terraform apply 실행
  - 컨트롤러 IP 확인
  - 접속 정보 출력

- [provision_a1_instance.sh](/Users/ian-mac/ian/dev/project/ian/oracle-a1-auto/scripts/provision_a1_instance.sh)
  - A1 이미지 조회
  - AD 조회 및 순회
  - A1 생성 반복 시도
  - 성공 시 공인 IP 출력

- [main.tf](/Users/ian-mac/ian/dev/project/ian/oracle-a1-auto/terraform/main.tf)
  - 네트워크
  - E2 컨트롤러
  - Dynamic Group / Policy
  - cloud-init 주입

- [.env.example](/Users/ian-mac/ian/dev/project/ian/oracle-a1-auto/.env.example)
  - 예시 환경 변수

## 보안 주의

- 개인키는 절대 공유하지 않는다.
- API signing private key는 서버 접속용 SSH 키와 다르다.
- `.env`에는 개인 환경 값이 들어가므로 레포에 올리지 않는다.

## 참고 문서

- [OCI Free Tier](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier.htm)
- [Always Free Resources](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm)
- [Managing Account Upgrades and Payment Method](https://docs.oracle.com/en-us/iaas/Content/Billing/Tasks/changingpaymentmethod.htm)
- [Managing Regions](https://docs.oracle.com/en-us/iaas/Content/Identity/Tasks/managingregions.htm)
- [Regions and Availability Domains](https://docs.oracle.com/en-us/iaas/Content/General/Concepts/regions.htm)
- [Oracle Cloud Free Tier FAQ](https://www.oracle.com/cloud/free/faq/)
