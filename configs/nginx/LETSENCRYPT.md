# Let's Encrypt for hypergraph.afrho.net

This setup uses HTTP-01 (webroot) to fetch a certificate and reuses it inside the nginx container.

## HTTP listener
- `configs/nginx/hypergraph.afrho.net.conf` now exposes:
  - Port 80 server for ACME at `/.well-known/acme-challenge/` (webroot `/var/www/certbot`) and redirects everything else to `https://<host>:8443`.
  - Port 8443 HTTPS server also serves the ACME path and proxies webapp/API/playground.

## Fetching a cert (host)
1) Ensure port 80 reaches this host.  
2) Export your email and run:
```
CERTBOT_EMAIL="you@example.com" DOMAIN="hypergraph.afrho.net" ./scripts/nginx_fetch_cert.sh
```
3) The script:
   - Prepares webroot `/var/www/certbot`
   - Runs `certbot certonly --webroot`
   - Copies `fullchain.pem` and `privkey.pem` to `configs/certs/hypergraph.afrho.net.{crt,key}`
4) Restart nginx (container) to pick up new cert:
```
docker compose -f deploy/docker-compose.hypergraph.yml restart nginx
```

## Notes
- If running nginx outside Docker, adjust the restart command accordingly (e.g., `sudo systemctl reload nginx`).
- For private/internal deployments without LE, keep using the bundled `configs/certs` files.
- The HTTPS listener remains on 8443; adjust your external LB/port-forward as needed.
