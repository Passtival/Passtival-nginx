# Passtival-nginx

> `api.passtival.co.kr` Nginx 로드밸런서 · 리버스 프록시 · TLS 종단 인프라

[![Deploy Nginx](https://github.com/goodjunseon/Passtival-nginx/actions/workflows/deploy-nginx.yml/badge.svg)](https://github.com/goodjunseon/Passtival-nginx/actions/workflows/deploy-nginx.yml)

---

## 프로젝트 소개

이 레포지토리는 Passtival API 서비스의 앞단 Nginx 서버 설정을 코드로 관리합니다. 설정 파일을 `main` 브랜치에 푸시하면 GitHub Actions가 AWS SSM을 통해 EC2 인스턴스에 자동으로 배포합니다.

**핵심 특징**

- **SSM 배포** — 포트 22 개방 없이 AWS Systems Manager로 원격 명령 실행
- **OIDC 인증** — GitHub Actions에서 장기 자격증명 없이 임시 STS 토큰으로 AWS 인증
- **자동 롤백** — `nginx -t` 검증 실패 시 타임스탬프 백업에서 자동 복원
- **인증서 자동갱신** — Let's Encrypt 인증서를 systemd 타이머로 1일 2회 갱신

---

## 아키텍처

### 배포 흐름

```
GitHub (push to main)
        │
        ▼
GitHub Actions
  ├─ OIDC → AWS STS (임시 자격증명)
  ├─ EC2 인스턴스 탐색 (태그: Role=nginx)
  ├─ 설정 번들 생성 (nginx/ + scripts/ + systemd/)
  └─ AWS SSM SendCommand
              │
              ▼
        EC2 (nginx)
          ├─ 기존 설정 백업 (타임스탬프)
          ├─ 번들 추출 → /opt/nginx
          ├─ install-nginx-config.sh 실행
          ├─ nginx -t 검증
          │    ├─ 성공 → systemctl reload nginx
          │    └─ 실패 → 백업 복원 후 에러 종료 (롤백)
          └─ 서비스 상태 확인
```

### 트래픽 흐름

```
클라이언트
    │
    ├─ HTTP :80  ──→ 301 HTTPS 리디렉션
    │
    └─ HTTPS :443
            │  TLS 1.2/1.3 종단
            │  HSTS 1년
            ▼
        Nginx (EC2)
            │  레이트 리밋: 20 req/s per IP, burst=40
            │  라운드로빈 + 수동 헬스체크
            ├─→ Backend A (172.31.45.252:8080)
            └─→ Backend B (172.31.34.216:8080)
```

---

## 디렉토리 구조

```
Passtival-nginx/
├── nginx/
│   ├── nginx.conf                          # 전역 설정 (worker, 레이트 리밋, WebSocket 맵)
│   └── sites-available/
│       └── api.passtival.co.kr.conf        # 업스트림, HTTP→HTTPS, HTTPS 서버 블록
│
├── scripts/
│   ├── install-nginx-config.sh             # 설정 파일 /etc/nginx에 복사 및 심링크
│   ├── certbot-init.sh                     # Let's Encrypt 최초 인증서 발급
│   └── certbot-renew.sh                    # 인증서 갱신 + nginx reload
│
├── systemd/
│   ├── certbot-renew.service               # certbot-renew.sh 실행 원샷 유닛
│   └── certbot-renew.timer                 # 03:00, 15:00 UTC 1일 2회 실행
│
├── .github/workflows/
│   └── deploy-nginx.yml                    # SSM 기반 자동 배포 워크플로
│
├── docs/
│   ├── nginx.config.md                     # Nginx 설정 해설 및 수정 가이드
│   ├── scripts.md                          # 배포·인증서 스크립트 해설
│   └── deploy-nginx-workflow.md            # 워크플로 동작 원리 및 트러블슈팅
│
└── RUNBOOK.md                              # 배포·검증·롤백 운영 절차서
```

---

## 주요 설정

| 항목 | 값 |
|------|-----|
| 도메인 | `api.passtival.co.kr` |
| 프로토콜 | HTTP → HTTPS 301 리디렉션, TLS 1.2 / 1.3 |
| 로드밸런싱 | 라운드로빈, `max_fails=3 fail_timeout=10s` |
| 업스트림 keepalive | 64 connections |
| 레이트 리밋 | 20 req/s per IP, burst=40, 초과 시 HTTP 429 |
| 인증서 | Let's Encrypt (1일 2회 자동갱신) |
| HSTS | `max-age=31536000; includeSubDomains` |
| 프록시 타임아웃 | connect 3s / send 60s / read 60s |
| 장애 복구 | `proxy_next_upstream error timeout invalid_header 500 502 503 504`, 최대 3회 재시도 |

---

## 배포

### 자동 배포 (push to main)

아래 경로의 파일이 변경된 커밋을 `main`에 푸시하면 워크플로가 자동 실행됩니다.

```
nginx/**
scripts/**
systemd/**
.github/workflows/deploy-nginx.yml
```

### 수동 배포 (workflow_dispatch)

GitHub Actions 탭 → **Deploy Nginx** → **Run workflow** 에서 실행합니다.

| 입력값 | 필수 | 기본값 | 설명 |
|--------|------|--------|------|
| `app_path` | 아니오 | `/opt/nginx` | EC2 내 설정 추출 경로 |
| `systemd_service` | 아니오 | `nginx` | 리로드할 systemd 서비스명 |
| `upstream_endpoints` | 예 | — | `host:port,host:port` 형식 |

### 자동 롤백

배포 후 `nginx -t` 검증 실패 시:

1. 가장 최근 타임스탬프 백업(`*.bak.YYYYMMDDHHMMSS`)에서 설정 복원
2. 복원 후 재검증
3. GitHub Actions 잡 실패로 종료 (slack 알림 등 연동 가능)

---

## 초기 서버 설정

EC2 인스턴스에 처음 nginx를 구성할 때 1회 수행합니다.

```bash
# 1. 설정 파일 설치
sudo /opt/nginx/scripts/install-nginx-config.sh

# 2. TLS 인증서 최초 발급 (DNS 전파 완료 후 실행)
sudo /opt/nginx/scripts/certbot-init.sh devops@passtival.co.kr

# 3. systemd 자동갱신 타이머 등록
sudo cp /opt/nginx/systemd/certbot-renew.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now certbot-renew.timer
```

---

## GitHub Secrets & Variables

Settings → **Secrets and variables** → **Actions** 에서 설정합니다.

### Secrets (암호화 저장)

| 이름 | 필수 | 설명 |
|------|------|------|
| `AWS_ROLE_TO_ASSUME` | 필수 | OIDC 연동 IAM Role ARN |
| `NGINX_UPSTREAM_ENDPOINTS` | 필수 | `host:port,host:port` 형식 백엔드 주소 목록 |

### Variables (평문 저장)

| 이름 | 기본값 | 설명 |
|------|--------|------|
| `NGINX_APP_PATH` | `/opt/nginx` | EC2 내 설정 추출 경로 |
| `NGINX_SYSTEMD_SERVICE` | `nginx` | 리로드할 systemd 서비스명 |

> **IAM 역할 필요 권한**: `ec2:DescribeInstances`, `ssm:SendCommand`, `ssm:GetCommandInvocation`, `ssm:ListCommandInvocations`, `ssm:DescribeInstanceInformation`

---

## 운영

### EC2 인스턴스에서 실행하는 명령어

```bash
# 설정 문법 검증
nginx -t

# 설정 반영 (무중단 리로드)
systemctl reload nginx

# 서비스 상태 확인
systemctl status nginx --no-pager

# 최근 200줄 로그 조회
journalctl -u nginx -n 200 --no-pager

# 인증서 갱신 타이머 상태
systemctl list-timers certbot-renew.timer
```

### 수동 롤백

```bash
# 최신 백업 확인
ls -lt /etc/nginx/nginx.conf.bak.*

# 백업 복원 (YYYYMMDDHHMMSS를 실제 타임스탬프로 대체)
sudo cp /etc/nginx/nginx.conf.bak.YYYYMMDDHHMMSS /etc/nginx/nginx.conf
sudo cp /etc/nginx/sites-available/api.passtival.co.kr.conf.bak.YYYYMMDDHHMMSS \
        /etc/nginx/sites-available/api.passtival.co.kr.conf
sudo cp /etc/nginx/conf.d/passtival-upstreams.conf.bak.YYYYMMDDHHMMSS \
        /etc/nginx/conf.d/passtival-upstreams.conf

# 검증 후 반영
nginx -t && systemctl reload nginx
```

---

## 문서

| 문서 | 내용 |
|------|------|
| [docs/nginx.config.md](docs/nginx.config.md) | Nginx 설정 구조 해설 및 수정 가이드 |
| [docs/scripts.md](docs/scripts.md) | 배포·인증서 스크립트 해설 및 변경 체크리스트 |
| [docs/deploy-nginx-workflow.md](docs/deploy-nginx-workflow.md) | 워크플로 동작 원리, 파라미터 우선순위, 트러블슈팅 |
| [RUNBOOK.md](RUNBOOK.md) | 배포 전 체크리스트, 검증 절차, 롤백 운영 문서 |
