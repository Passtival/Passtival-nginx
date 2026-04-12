# Nginx 설정 해설 문서

## 1) 문서 목적
이 문서는 현재 레포의 Nginx 설정 파일 구조와 동작 의도를 설명한다.
팀원이 설정을 변경할 때 영향 범위를 빠르게 파악하고, 안전하게 수정하도록 돕는 것이 목적이다.

적용 대상 파일:
- `nginx/nginx.conf`
- `nginx/sites-available/api.passtival.co.kr.conf`

---

## 2) 파일 구조와 역할

### `nginx/nginx.conf` (전역 설정)
- worker/이벤트/HTTP 공통 설정 담당
- 로깅 포맷, keepalive, `server_tokens` 등 운영 공통 정책 포함
- rate limiting zone 정의
- WebSocket/SSE용 `map` 정의
- 마지막에 `sites-enabled/*.conf` include

### `nginx/sites-available/api.passtival.co.kr.conf` (도메인별 설정)
- 업스트림 백엔드 풀 정의
- `80 -> 443` 리다이렉트 서버 블록
- `443 ssl http2` 서버 블록
- 프록시 헤더 전달, timeout, passive health 관련 우회 설정

---

## 3) 핵심 동작 요약

1. 클라이언트가 `http://api.passtival.co.kr`로 접속하면 301로 HTTPS 강제 전환
2. HTTPS 요청은 Nginx에서 TLS 종료 후 업스트림으로 프록시
3. 업스트림 2대에 round-robin 분산
4. 장애/타임아웃/5xx 응답 시 `proxy_next_upstream` 기준으로 다른 서버로 우회
5. 요청량이 과도하면 `limit_req`로 제한(429)

---

## 4) 전역 설정 상세 (`nginx/nginx.conf`)

### 4.1 성능/기본 운영
- `worker_processes auto;`
- `worker_connections 1024;`
- `sendfile on;`, `tcp_nopush on;`, `tcp_nodelay on;`
- `keepalive_timeout 65;`
- `server_tokens off;` (버전 노출 최소화)

### 4.2 로깅
- `log_format main ...`
- `access_log /var/log/nginx/access.log main;`
- `error_log /var/log/nginx/error.log warn;`

### 4.3 Rate limiting
- `limit_req_zone $binary_remote_addr zone=api_rl:10m rate=20r/s;`
- `limit_req_status 429;`

의미:
- 클라이언트 IP 기준으로 초당 20 요청을 기본 제한
- 제한 초과 시 HTTP 429 응답

### 4.4 WebSocket/SSE 헤더 지원
- `map $http_upgrade $connection_upgrade { ... }`

의미:
- 업그레이드 요청이 있으면 `Connection: upgrade`
- 일반 요청은 `Connection: close`

---

## 5) 사이트 설정 상세 (`api.passtival.co.kr.conf`)

### 5.1 업스트림 풀
```nginx
upstream passtival_backend {
    include /etc/nginx/conf.d/passtival-upstreams.conf;
    keepalive 64;
}
```

의미:
- `/etc/nginx/conf.d/passtival-upstreams.conf`에 정의된 백엔드 목록을 포함
- 해당 파일은 배포 워크플로가 `NGINX_UPSTREAM_ENDPOINTS` Secret 값으로 생성
- `max_fails`/`fail_timeout`으로 passive health 기반 일시 제외

### 5.2 HTTP 서버 블록 (80)
- `return 301 https://api.passtival.co.kr$request_uri;`
- 모든 평문 트래픽을 HTTPS로 강제

### 5.3 HTTPS 서버 블록 (443)
- `listen 443 ssl http2;`
- 인증서 경로:
  - `/etc/letsencrypt/live/api.passtival.co.kr/fullchain.pem`
  - `/etc/letsencrypt/live/api.passtival.co.kr/privkey.pem`
- HSTS 적용:
  - `Strict-Transport-Security: max-age=31536000; includeSubDomains`

### 5.4 프록시/우회/타임아웃
- 전달 헤더:
  - `Host`
  - `X-Real-IP`
  - `X-Forwarded-For`
  - `X-Forwarded-Proto`
- 업그레이드 헤더:
  - `Upgrade`
  - `Connection`
- timeout:
  - `proxy_connect_timeout 3s`
  - `proxy_send_timeout 60s`
  - `proxy_read_timeout 60s`
- 우회 정책:
  - `proxy_next_upstream error timeout invalid_header http_500 http_502 http_503 http_504;`
  - `proxy_next_upstream_tries 3;`

---

## 6) 팀 수정 가이드

### 자주 바꾸는 항목
1. `NGINX_UPSTREAM_ENDPOINTS` Secret 값(또는 수동 실행 입력)
2. rate limiting 값(`rate`, `burst`)
3. timeout 값
4. TLS 정책(`ssl_protocols`, HSTS 강도)
5. 우회 정책(`proxy_next_upstream` 조건)

### 수정 시 주의사항
1. 업스트림 서버 개수/주소 변경 시 장애 우회 시나리오 재검증
2. rate limit 강화 시 정상 사용자 차단 여부 확인
3. timeout 과도 축소 시 오탐 장애 가능성 확인
4. HSTS 정책 변경 시 브라우저 캐시 영향 고려
5. 인증서 경로/권한 오류 시 서비스 즉시 장애 가능

---

## 7) 검증 절차

설정 변경 후 기본 검증:
1. 문법 확인
   - `nginx -t`
2. 반영
   - `systemctl reload nginx`
3. 상태 확인
   - `systemctl status nginx --no-pager`
   - `journalctl -u nginx -n 200 --no-pager`
4. 기능 확인
   - HTTP -> HTTPS 301
   - HTTPS 정상 응답
   - 분산 라우팅
   - 백엔드 1대 중지 시 우회
   - 과도 요청 시 429

---

## 8) 관련 문서
- `docs/deploy-nginx-workflow.md` (GitHub Actions 배포 워크플로 해설)
- `RUNBOOK.md` (운영 배포/롤백 절차)
- `PLANS.md` (실행 계획서)
