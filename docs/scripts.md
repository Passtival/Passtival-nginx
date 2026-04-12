# Scripts 문서화 가이드

## 1) 문서 목적
이 문서는 `scripts/` 디렉터리의 배포/인증서 스크립트를 팀원이 이해하고,
안전하게 수정/개선할 수 있도록 설명한다.

대상 파일:
- `scripts/install-nginx-config.sh`
- `scripts/certbot-init.sh`
- `scripts/certbot-renew.sh`

---

## 2) 실행 순서(권장)
1. `install-nginx-config.sh`
2. `certbot-init.sh <email>`
3. `certbot-renew.sh` (수동 점검 또는 systemd timer로 주기 실행)

---

## 3) 스크립트별 상세

## 3.1 `install-nginx-config.sh`

### 목적
- 레포의 Nginx 설정 파일을 시스템 경로(`/etc/nginx`)로 설치한다.

### 주요 동작
1. `/etc/nginx/sites-available`, `/etc/nginx/sites-enabled` 디렉터리 생성
2. `nginx/nginx.conf`를 `/etc/nginx/nginx.conf`로 복사
3. 사이트 설정 파일 복사
4. `nginx/upstreams.conf`를 `/etc/nginx/conf.d/passtival-upstreams.conf`로 복사
5. `sites-enabled` 심볼릭 링크 생성(또는 교체)

### 입력값
- 별도 인자 없음
- 내부 고정값:
  - `DOMAIN=api.passtival.co.kr`

### 전제 조건
- `sudo` 권한 필요
- 레포 구조(`nginx/...`) 유지 필요
- `${REPO_ROOT}/nginx/upstreams.conf` 파일 필요 (배포 워크플로에서 생성)

### 실패 포인트
- 권한 부족으로 `cp`, `ln` 실패
- 대상 파일 누락 시 복사 실패

### 자주 수정하는 부분
- 도메인 변경 시 `DOMAIN` 값
- 다중 도메인 운영 시 사이트 파일 복사/링크 로직 확장

---

## 3.2 `certbot-init.sh`

### 목적
- 최초 Let's Encrypt 인증서 발급을 수행한다.

### 주요 동작
1. 이메일 인자 검사
2. `certbot`, `python3-certbot-nginx` 설치
3. `certbot certonly --nginx`로 인증서 발급

### 입력값
- 필수 인자: 이메일 주소
- 예시:
  - `./scripts/certbot-init.sh devops@passtival.co.kr`

### 전제 조건
- Ubuntu 계열 패키지 매니저(`apt-get`) 사용 가능
- 80/443 포트 및 DNS(`api.passtival.co.kr`) 접근 가능
- `sudo` 권한 필요

### 실패 포인트
- 이메일 미입력 (즉시 종료)
- DNS 미전파/방화벽 이슈로 ACME 검증 실패
- 패키지 설치 실패

### 자주 수정하는 부분
- 도메인 변경 시 `DOMAIN`
- 배포 환경이 Ubuntu가 아닐 경우 패키지 설치 부분 대체 필요

---

## 3.3 `certbot-renew.sh`

### 목적
- 인증서 갱신 후 Nginx reload를 수행한다.

### 주요 동작
1. `certbot renew --quiet`
2. 갱신이 발생하면 deploy-hook으로 `systemctl reload nginx`

### 입력값
- 없음

### 전제 조건
- certbot 설치 완료
- systemd 서비스명이 `nginx`이거나 해당 이름으로 동작
- `sudo` 권한 필요

### 실패 포인트
- certbot 미설치
- systemd 서비스명 불일치로 reload 실패

### 자주 수정하는 부분
- 서비스명이 다를 경우 deploy-hook의 `nginx` 변경
  - 예: `systemctl reload nginx-custom`

---

## 4) 공통 규칙
- 모든 스크립트는 `set -euo pipefail` 사용
  - 오류 발생 시 즉시 중단
  - 정의되지 않은 변수 사용 방지
- 운영 서버에서 실행 시 표준 출력/에러 로그를 반드시 보관
- 변경 후 `bash -n scripts/*.sh`로 문법 점검 권장

---

## 5) 변경 체크리스트
1. 도메인/경로/서비스명 변경이 모든 스크립트에 일관되게 반영됐는지
2. 배포 워크플로(`deploy-nginx.yml`)와 스크립트 가정이 일치하는지
3. `nginx -t` 및 `systemctl status nginx` 검증 단계가 유지되는지
4. 권한(`sudo`)과 대상 경로(`/etc/nginx`, `/opt/nginx`)가 환경과 맞는지

---

## 6) 관련 문서
- `docs/deploy-nginx-workflow.md`
- `docs/nginx.config.md`
- `RUNBOOK.md`
