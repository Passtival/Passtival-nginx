# Passtival Nginx 운영 런북

## 1. 배포 전 준비
1. 서버에 레포를 `/opt/passtival-nginx`로 배치한다.
2. 스크립트 실행 권한을 부여한다.
   - `chmod +x /opt/passtival-nginx/scripts/*.sh`
3. Nginx 설정을 설치한다.
   - `/opt/passtival-nginx/scripts/install-nginx-config.sh`

## 2. 인증서 발급/자동 갱신
1. 최초 발급
   - `/opt/passtival-nginx/scripts/certbot-init.sh <email>`
2. systemd 유닛 설치
   - `cp /opt/passtival-nginx/systemd/certbot-renew.service /etc/systemd/system/`
   - `cp /opt/passtival-nginx/systemd/certbot-renew.timer /etc/systemd/system/`
   - `systemctl daemon-reload`
   - `systemctl enable --now certbot-renew.timer`
3. 타이머 확인
   - `systemctl list-timers certbot-renew.timer`

## 3. 반영 절차 (검증 -> reload -> 상태 확인)
1. 문법 검증
   - `nginx -t`
2. 반영
   - `systemctl reload nginx`
3. 상태 확인
   - `systemctl status nginx --no-pager`
   - `journalctl -u nginx -n 200 --no-pager`

## 4. 검증 체크
1. HTTP -> HTTPS 리다이렉트
   - `curl -I http://api.passtival.co.kr`
   - 기대: `301` + `Location: https://api.passtival.co.kr/...`
2. 인증서 상태
   - `echo | openssl s_client -connect api.passtival.co.kr:443 -servername api.passtival.co.kr 2>/dev/null | openssl x509 -noout -issuer -subject -dates`
3. 분산 라우팅
   - 반복 요청 후 백엔드 로그에서 두 서버 모두 트래픽 수신 확인
4. 장애 우회
   - 백엔드 1대 중지 후 서비스 지속 여부 확인
5. rate limit
   - 단시간 과다 요청 시 `429` 응답 확인

## 5. 롤백 절차
1. 직전 안정 설정으로 복구
   - `cp /etc/nginx/nginx.conf.bak /etc/nginx/nginx.conf`
   - `cp /etc/nginx/sites-available/api.passtival.co.kr.conf.bak /etc/nginx/sites-available/api.passtival.co.kr.conf`
2. 문법 재검증
   - `nginx -t`
3. 재반영
   - `systemctl reload nginx || systemctl restart nginx`
4. 복구 확인
   - `systemctl status nginx --no-pager`
   - `journalctl -u nginx -n 200 --no-pager`

## 6. 운영 관측 기준
1. 접속 테스트 전/후 `200/301/5xx` 비율 비교
2. `journalctl -u nginx`에서 에러 로그 급증 여부 확인
