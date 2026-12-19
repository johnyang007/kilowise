# Backend setup

Kilowise requires [TeslaMate](https://github.com/teslamate-org/teslamate), [Kilowise Server](https://github.com/johnyang007/kilowise-server), and secure iPhone-to-API connectivity.

Kilowise Server is not optional. TeslaMate does not serve the API this app reads, so a standalone TeslaMate installation will not work. Deploy the backend beside TeslaMate — adding it to the existing TeslaMate Docker Compose file is the simplest way — and give the app the backend's address.

> **Important:** Public Kilowise Server deployments should use a strong bearer token over HTTPS. The backend's public mode enforces that boundary. A direct public HTTP IP-and-port deployment is supported only as an explicit compatibility mode and exposes credentials and vehicle history to interception.

Do not expose PostgreSQL, Mosquitto/MQTT, Tesla account tokens, or the API directly without access control.

## Protocol upgrade

Deploy a server with the [v2 contract](api-compatibility.md) together with this build.
Forward both `/v2` and `/v2/*`, preserve binary bodies and flush each stream frame.
Keep the existing probe paths. Remove the previous app before installing this build.
Local preferences and cached data will be lost. Reconnect and sync from TeslaMate.

## Generic Docker Compose example

Merge a service like this into your existing TeslaMate Compose project and replace every placeholder. The [backend repository](https://github.com/johnyang007/kilowise-server) carries the authoritative guide, including a complete Compose file for a fresh TeslaMate install.

```yaml
services:
  kilowise-server:
    build:
      context: ./kilowise-server      # git clone beside docker-compose.yml
      dockerfile: docker/Dockerfile
    restart: unless-stopped
    depends_on:
      - database
      - mosquitto
    environment:
      DATABASE_USER: "${DATABASE_USER}"
      DATABASE_PASS: "${DATABASE_PASSWORD}"
      DATABASE_NAME: "${DATABASE_NAME}"
      DATABASE_HOST: database
      MQTT_HOST: mosquitto
      API_TOKEN: "${KILOWISE_API_TOKEN}"
      TIMEZONE: "${TIME_ZONE}"
    expose:
      - "8080"
```

`expose` makes the port available to other Compose services without publishing it on every network interface. Put a protected proxy on the same Docker network or connect through a private overlay network.

## Secure access choices

- Tailscale or another authenticated VPN, with no public API listener
- Caddy, nginx, Traefik, or a cloud load balancer terminating HTTPS; Kilowise Server enforces bearer authentication on every data route
- HTTP Basic Authentication at the reverse proxy
- Bearer authentication at the reverse proxy, including all read routes

Use a publicly trusted certificate for public hostnames. Kilowise does not disable TLS verification. Do not put secrets in URL query parameters; URLs can be recorded by proxies and logs.

For a direct address such as `http://203.0.113.10:1234`, set
`PUBLIC_DEPLOYMENT=true`, `PUBLIC_BASE_URL` to the exact origin, and
`ALLOW_INSECURE_PUBLIC_HTTP=true`, then enable **Allow insecure HTTP** in the
app. This is interoperable, not secure: the token and location data are
unencrypted. Prefer the Caddy public Compose stack in the backend repository.

## Verification

From a device on the intended network:

1. `/api/ping` should return success without application authentication when configured that way.
2. `/v2/vehicles` should reject missing or wrong proxy credentials.
3. `/v2/vehicles` should succeed with the intended credentials.
4. The backend's forwarded command and wake-up routes should remain disabled; Kilowise never calls them.

Enter only the protected backend base URL in Kilowise onboarding — not TeslaMate's port 4000 or Grafana's port 3000. Do not place deployment-specific values in this repository.
