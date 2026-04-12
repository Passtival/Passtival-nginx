# deploy-nginx.yml 해설 문서

## 1) 문서 목적
이 문서는 `.github/workflows/deploy-nginx.yml`의 동작을 팀원이 빠르게 이해하고,
안전하게 변경/개선/수정할 수 있도록 작성한 기술 해설서다.

핵심 목표는 다음이다.
- 워크플로 실행 조건과 배포 흐름을 명확히 이해한다.
- 어떤 값을 어디서 바꿔야 하는지 빠르게 찾는다.
- 실패 시 어떤 지점에서 원인 파악/복구를 해야 하는지 안다.

---

## 2) 워크플로 개요

파일: `.github/workflows/deploy-nginx.yml`

이 워크플로는 AWS OIDC 인증 후 SSM으로 EC2에 접속해 Nginx 설정을 배포한다.

기본 플로우:
1. `main` 브랜치에서 워크플로 실행
2. AWS Role Assume (OIDC)
3. 태그 `Role=nginx`인 실행 중 EC2 탐색
4. 레포의 `nginx/`, `scripts/`, `systemd/` 번들 생성
5. SSM `AWS-RunShellScript`로 대상 서버에 전송/압축해제
6. 서버에서 설정 설치
7. `nginx -t` 검증
8. 성공 시 `systemctl reload`
9. 실패 시 백업 설정으로 롤백 후 종료

---

## 3) 실행 조건 (Trigger)

### 자동 실행 (push)
- 브랜치: `main`
- 경로 필터:
  - `nginx/**`
  - `scripts/**`
  - `systemd/**`
  - `.github/workflows/deploy-nginx.yml`

### 수동 실행 (workflow_dispatch)
- 입력값:
  - `app_path` (기본: `/opt/nginx`)
  - `systemd_service` (기본: `nginx`)
  - `upstream_endpoints` (예: `10.0.0.10:8080,10.0.0.11:8080`)

---

## 4) 인증/권한 구성

### GitHub Actions permissions
- `id-token: write`
- `contents: read`

### AWS 인증
- `aws-actions/configure-aws-credentials`를 commit SHA로 pin 하여 사용
- `secrets.AWS_ROLE_TO_ASSUME`로 IAM Role Assume

### 필요한 AWS 권한(개요)
워크플로가 정상 작동하려면 Assume 대상 Role에 최소한 아래 계열 권한이 필요하다.
- EC2 조회: `ec2:DescribeInstances`
- SSM 명령: `ssm:SendCommand`, `ssm:GetCommandInvocation`, `ssm:ListCommandInvocations`, `ssm:DescribeInstanceInformation`

팀 정책에 맞춰 리소스 범위 제한(태그/문서/인스턴스) 적용을 권장한다.

---

## 5) 설정 값 우선순위

워크플로는 배포 경로/서비스명을 아래 우선순위로 결정한다.

### APP_PATH
1. `workflow_dispatch` 입력 `app_path`
2. Repository Variable `NGINX_APP_PATH`
3. 기본값 `/opt/nginx`

### SERVICE_NAME
1. `workflow_dispatch` 입력 `systemd_service`
2. Repository Variable `NGINX_SYSTEMD_SERVICE`
3. 기본값 `nginx`

### UPSTREAM_ENDPOINTS
1. `workflow_dispatch` 입력 `upstream_endpoints`
2. Repository Secret `NGINX_UPSTREAM_ENDPOINTS`
3. 값이 비어 있으면 실패

환경 기본값:
- `AWS_REGION=ap-northeast-2`
- `EC2_TARGET_TAG_KEY=Role`
- `EC2_TARGET_TAG_VALUE=nginx`

---

## 6) 배포 상세 동작

### 6.1 타깃 서버 탐색
- `aws ec2 describe-instances`로 `Role=nginx`, `running` 필터링
- 대상이 없으면 즉시 실패

### 6.2 번들 생성
- 로컬 러너에서 `nginx`, `scripts`, `systemd` 디렉터리를 `tar.gz`로 압축
- SSM 전달을 위해 base64 문자열로 변환 후 chunk 분할

### 6.3 서버 배포 스크립트(SSM commands)
서버에서 순차 실행:
1. `/etc/nginx/nginx.conf`와 사이트 설정 백업 (`.bak.<timestamp>`)
2. `/etc/nginx/conf.d/passtival-upstreams.conf` 백업
3. `/opt/nginx`(또는 지정 경로)에 번들 압축 해제
4. `UPSTREAM_ENDPOINTS`로 `${APP_PATH}/nginx/upstreams.conf` 생성
5. `scripts/install-nginx-config.sh` 실행
6. `nginx -t` 검증
7. 검증 실패 시 최신 백업 복원 + 재검증 후 실패 종료
8. 검증 성공 시 `systemctl reload <service>`
9. `systemctl is-active --quiet <service>` 확인

### 6.4 실행 결과 판정
- 각 인스턴스에 대해 `aws ssm wait command-executed` 수행
- 상태가 `Success`가 아니면 표준 출력/에러 출력 수집 후 실패 처리

---

## 7) 롤백 로직 설명

`nginx -t` 실패 시 워크플로는 서버에서 아래를 시도한다.
1. 가장 최근 백업 파일 검색
2. `nginx.conf`, 사이트 conf, `passtival-upstreams.conf` 복원
3. `nginx -t` 재검증
4. 최종적으로 job 실패 처리

중요:
- 현재 롤백 트리거는 `nginx -t` 실패 케이스 중심이다.
- `reload` 단계 실패/비정상 상태에 대한 롤백 자동화는 추가 개선 가능하다.

---

## 8) 팀 수정 가이드

### 자주 바꾸는 지점
1. 대상 서버 태그 조건
   - `EC2_TARGET_TAG_KEY`, `EC2_TARGET_TAG_VALUE`
2. 배포 경로
   - 기본 `/opt/nginx` 또는 `NGINX_APP_PATH`
3. 서비스명
   - 기본 `nginx` 또는 `NGINX_SYSTEMD_SERVICE`
4. 업스트림 엔드포인트
   - `NGINX_UPSTREAM_ENDPOINTS` Secret (콤마 구분 `host:port`)
5. 트리거 경로
   - `on.push.paths`에 새 디렉터리 추가
6. 롤백 정책
   - SSM command 내부 롤백 분기 확장

### 변경 시 체크리스트
1. `main` 브랜치 보호 정책과 충돌 없는지 확인
2. `AWS_ROLE_TO_ASSUME`가 대상 계정/리전에 맞는지 확인
3. `NGINX_UPSTREAM_ENDPOINTS` 값 형식(`host:port,host:port`) 확인
4. 서버에 SSM Agent 등록 상태 확인
5. `install-nginx-config.sh` 경로/권한 변경 영향 확인
6. 실패 로그 수집(`get-command-invocation`) 유지 여부 확인

---

## 9) 개선 제안(후속 작업 후보)
1. 헬스체크 게이트 추가
   - `reload` 후 `curl` 기반 엔드포인트 확인 실패 시 자동 롤백
2. Canary 배포
   - 대상 인스턴스를 순차 배포하고 단계별 성공 확인
3. 동시성 제어
   - workflow `concurrency` 설정으로 중복 배포 방지
4. 서비스명/사용자 표준화
   - 미정값 확정 후 vars/secrets 정책 문서화
5. 배포 아티팩트 버전 추적
   - 릴리스 SHA/타임스탬프를 서버 파일로 남겨 추적성 강화

---

## 10) 문제 해결 포인트

### 케이스 A: "No running EC2 instances found..."
- 원인: 태그 불일치, 인스턴스 중지, 리전 불일치
- 조치: 태그/리전/상태 확인

### 케이스 B: SSM 명령 실패
- 원인: IAM 권한 부족, SSM Agent 비정상, 네트워크/엔드포인트 이슈
- 조치: IAM policy 점검, SSM managed instance 상태 확인

### 케이스 C: `nginx -t` 실패
- 원인: 설정 문법 오류, 참조 파일/인증서 경로 오류
- 조치: 출력 로그 확인 후 설정 수정, 인증서 경로 점검

### 케이스 D: `reload` 후 inactive
- 원인: 서비스명 오타, unit 파일 상태 문제, 설정 충돌
- 조치: `systemctl status <service>`, `journalctl -u <service>` 확인

---

## 11) 참조 파일
- `.github/workflows/deploy-nginx.yml`
- `scripts/install-nginx-config.sh`
- `scripts/certbot-init.sh`
- `scripts/certbot-renew.sh`
- `RUNBOOK.md`
