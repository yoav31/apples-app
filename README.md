# 🍎 Apples App

A small "Hello World" web application that reads from MongoDB and shows **how many apples are in the database**.

The whole architecture (Node.js app, MongoDB and an HAProxy load balancer) runs in Docker containers. It is defined as code and comes up from scratch with a single command.

---

## Table of contents

- [Architecture](#architecture)
- [Quick start](#quick-start)
- [Project structure](#project-structure)
- [Components](#components)
- [Network topology](#network-topology)
- [Scripts](#scripts)
- [Tests](#tests)
- [CI/CD pipeline](#cicd-pipeline)
- [Design decisions](#design-decisions)
- [Troubleshooting](#troubleshooting)
- [Possible improvements](#possible-improvements)
- [Use of AI](#use-of-ai)

---

## Architecture

```mermaid
flowchart TB
    user(["👤 Browser<br/>http://localhost:8088"])

    subgraph host["Linux host (Docker)"]
        subgraph frontend["network: frontend"]
            haproxy["🔀 haproxy<br/>Load balancer<br/>port 80 → host 8088"]
        end

        app1["🟢 app1<br/>Node.js + Express<br/>port 3000"]
        app2["🟢 app2<br/>Node.js + Express<br/>port 3000"]

        subgraph backend["network: backend"]
            mongo[("🍃 mongo<br/>MongoDB 7<br/>port 27017")]
        end

        vol[("💾 volume<br/>mongo-data")]
    end

    user -->|HTTP| haproxy
    haproxy -->|least connections| app1
    haproxy -->|least connections| app2
    haproxy -.->|"health check<br/>GET /health every 5s"| app1
    haproxy -.->|"health check<br/>GET /health every 5s"| app2
    app1 -->|query apples| mongo
    app2 -->|query apples| mongo
    mongo --- vol
```

**How a request flows:**

1. The browser sends a request to `http://localhost:8088`.
2. **HAProxy** receives it and forwards it to the healthy app container with the fewest open connections (least connections). When both are equally free, they take turns.
3. The **Node.js** app asks **MongoDB** for the document `{ name: "apples" }`.
4. The app returns an HTML page with the apples quantity (**5**) and the name of the container that answered.

Each component runs in **its own container**. Only HAProxy is published to the host. The app containers and the database are reachable only inside the Docker networks.

---

## Quick start

### Prerequisites

- Any Linux distribution (tested on **Ubuntu 24.04**, also works in WSL2)
- **Docker** and the **Docker Compose v2 plugin**
  - If Docker is missing, `deploy.sh` installs it with the official script (needs `sudo`).
  - If only Compose is missing:
    ```bash
    sudo apt-get install -y docker-compose-v2      # Ubuntu / Debian repositories
    # or
    sudo apt-get install -y docker-compose-plugin  # Docker's official repository
    ```
- `git` and `curl`

### Run

**1. Clone the repository**

```bash
git clone <repo-url>
```

**2. Go into the project folder**

```bash
cd apples-app
```

**3. Deploy**

Builds the image, starts all containers and runs the tests:

```bash
./scripts/deploy.sh
```

**4. Open the app**

Open **http://localhost:8088** in a browser.

Refresh the page a few times: the line **"Served by container: ..."** changes between the two app containers. That is the load balancer at work.

### Remove everything

```bash
./scripts/destroy.sh
```

---

## Project structure

```
apples-app/
├── .github/workflows/
│   └── ci-cd.yml           # GitHub Actions pipeline
├── app/                    # Node.js web application
│   ├── Dockerfile          # How the app image is built
│   ├── .dockerignore
│   ├── package.json        # Dependencies: express, mongodb
│   ├── package-lock.json
│   └── server.js           # The web server
├── mongo-init/
│   └── init.js             # Seeds the database on first start
├── haproxy/
│   └── haproxy.cfg         # Load balancer configuration
├── scripts/
│   ├── deploy.sh           # Provision everything from scratch + run tests
│   ├── test.sh             # Automated checks
│   └── destroy.sh          # Remove everything
├── docker-compose.yml      # The whole architecture as code
└── README.md
```

---

## Components

| Component | Image | Role | Exposed to host |
|---|---|---|---|
| **haproxy** | `haproxy:3.0-alpine` | Load balancer and the single entry point | ✅ port `8088` → `80` |
| **app1**, **app2** | built from `app/Dockerfile` (`node:22-alpine`) | Express web server that reads from MongoDB | ❌ |
| **mongo** | `mongo:7` | Database holding the fruits collection | ❌ |

### The application (`app/server.js`)

| Endpoint | Returns |
|---|---|
| `GET /` | HTML page: *"There are **5** apples in the database"*, plus the name of the container that served it |
| `GET /health` | `OK`. Used by the Docker health check, by the HAProxy health check and by the tests |

Settings come from environment variables (`MONGO_URL`, `DB_NAME`, `PORT`), so the same image runs unchanged in any environment.

On startup the app retries the MongoDB connection (10 attempts, 3 seconds apart) instead of crashing if the database is still starting.

### The data (`mongo-init/init.js`)

The first time MongoDB starts with an empty volume, it runs every script in `/docker-entrypoint-initdb.d`. This script creates the `fruitsdb` database and inserts:

```json
[
  { "_id": 1, "name": "apples",   "qty": 5, "rating": 3 },
  { "_id": 2, "name": "bananas",  "qty": 7, "rating": 1, "microsieverts": 0.1 },
  { "_id": 3, "name": "oranges",  "qty": 6, "rating": 2 },
  { "_id": 4, "name": "avocados", "qty": 3, "rating": 5 }
]
```

The data lives in the named volume `mongo-data`, so it survives container restarts. `destroy.sh` deletes the volume, so the next deploy starts with fresh data.

---

## Network topology

```
                      host port 8088
                            │
              ┌─────────────▼─────────────┐
 frontend     │          haproxy          │
 network      └─────────────┬─────────────┘
              ┌─────────────┴─────────────┐
              ▼                           ▼
        ┌──────────┐                ┌──────────┐
        │   app1   │                │   app2   │   ← on both networks
        └─────┬────┘                └─────┬────┘
              └─────────────┬─────────────┘
 backend      ┌─────────────▼─────────────┐
 network      │           mongo           │
              └───────────────────────────┘
```

| Network | Members | Purpose |
|---|---|---|
| `frontend` | haproxy, app1, app2 | The load balancer talks to the apps |
| `backend` | app1, app2, mongo | The apps talk to the database |

- **HAProxy is not on the `backend` network**, so it cannot reach the database at all.
- **MongoDB has no published port**, so it cannot be reached from outside Docker.
- Containers find each other **by service name** through Docker's built-in DNS (for example `mongodb://mongo:27017`), with no hard-coded IP addresses.

To see it live:

```bash
docker compose ps
docker network inspect apples-app_frontend --format '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{"\n"}}{{end}}'
docker network inspect apples-app_backend  --format '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{"\n"}}{{end}}'
```

---

## Scripts

| Script | What it does |
|---|---|
| `scripts/deploy.sh` | 1. Checks Docker and Compose (installs Docker if missing). 2. Builds the image and starts all containers. 3. Waits until the app is healthy through the load balancer. 4. Runs `test.sh`. |
| `scripts/test.sh` | Runs the automated checks below against the running stack. |
| `scripts/destroy.sh` | Removes containers, networks, the data volume and the locally built image. |

All scripts use `set -euo pipefail`, so they stop at the first error, and they work no matter which directory they are called from.

The host port can be changed if 8088 is busy:

```bash
APP_PORT=9090 ./scripts/deploy.sh
```

---

## Tests

`./scripts/test.sh` checks:

| # | Test | How |
|---|---|---|
| 1 | The app is healthy | `GET /health` through HAProxy returns `OK` |
| 2 | **The page shows the number of apples in the DB** | Reads `qty` directly from MongoDB and compares it with the number on the page, so the test checks real data and not a hard-coded value |
| 3 | Every component runs in its own container | `haproxy`, `app1`, `app2` and `mongo` are all running |
| 4 | The load balancer works | 10 requests are served by 2 different app containers |
| 5 | The database is isolated | Port `27017` is not reachable from the host |

Example output:

```
==> Running tests
  PASS health endpoint returns OK
  PASS page shows 5 apples, same as the database (5)
  PASS containers running: app1 app2 haproxy mongo
  PASS load balancer used 2 different app containers in 10 requests
  PASS MongoDB is not exposed outside the Docker network

All tests passed.
```

### Failover demo

Stop one app container and the site keeps working:

```bash
docker stop apples-app1
for i in 1 2 3 4; do curl -s localhost:8088 | grep -o 'container: [a-z0-9]*'; done
docker logs apples-haproxy 2>&1 | grep app1      # "Server apps/app1 is DOWN"
docker start apples-app1
```

The response header `X-Server` shows which container answered: `curl -sI localhost:8088 | grep -i x-server`

#### When is an app declared DOWN?

HAProxy marks an app **DOWN** after **3 failed health checks in a row** (`fall 3`), and stops sending it traffic. How long that takes depends on how the app failed:

| Settings in `haproxy.cfg` | Value | Meaning |
|---|---|---|
| `inter` | 5s | Check every 5 seconds while the app is healthy |
| `fastinter` | 1s | After the first failure, check every second |
| `fall` | 3 | 3 failures in a row → DOWN |
| `rise` | 2 | 2 successes in a row → back UP |
| `timeout connect` / `timeout check` | 3s / 2s | How long one check waits for a connection / for the answer |

| How the app failed | Why | Time until DOWN |
|---|---|---|
| **Container stopped** (`docker stop`, host down) | Its IP is gone, so every check waits for the 3s connect timeout: up to 5s until the next check, then 3 checks of 3s with 1s between them | **about 11–16 seconds** (measured: 13–16s) |
| **Process crashed, or `/health` returns an error** | Each check fails immediately (connection refused or non-200) | **about 2–7 seconds** |

- **Until the app is DOWN**, HAProxy can still send it requests, but every failed request is retried on the other container (`retries`, `option redispatch`, `retry-on`). Users wait a little longer but get no errors.
- **Failed user requests do not count** toward DOWN. Only the active health checks decide.
- **Coming back:** after `docker start`, 2 successful checks bring the app back UP, in about 1–6 seconds (measured: 6s).
- **Faster detection** is possible with a lower `inter` or `fall`, at the cost of more checks and more false alarms from short hiccups.

---

## CI/CD pipeline

The pipeline is defined in [`.github/workflows/ci-cd.yml`](.github/workflows/ci-cd.yml) and runs on **GitHub Actions**.

```mermaid
flowchart LR
    push(["git push / pull request"]) --> test
    subgraph test["Job 1: test"]
        direction TB
        t1["Clean Ubuntu VM"] --> t2["./scripts/deploy.sh<br/>provision from scratch"] --> t3["./scripts/test.sh<br/>5 checks"] --> t4["./scripts/destroy.sh"]
    end
    test -->|"tests passed<br/>(main branch only)"| publish
    subgraph publish["Job 2: publish"]
        direction TB
        p1["Build app image"] --> p2["Push to GitHub<br/>Container Registry"]
    end
```

| Job | When | What it does |
|---|---|---|
| **test** (CI) | Every push to `main`, every pull request, or manually | Starts a clean Ubuntu VM, runs the same `deploy.sh` a reviewer would run, and fails the build if any test fails. On failure it prints the container logs. It always cleans up at the end. |
| **publish** (CD) | Only on `main`, and only if `test` passed | Builds the app image and pushes it to **GitHub Container Registry** as `ghcr.io/<owner>/apples-app`, tagged `latest` and with the commit SHA. |

- The registry login uses `GITHUB_TOKEN`, a temporary token GitHub creates for each run, so no passwords are stored in the repository.
- The commit-SHA tag means every image can be traced back to the exact code that built it.

---

## Design decisions

| Decision | Why |
|---|---|
| **Docker Compose** for orchestration | One declarative file describes the whole architecture. Simple to run on any Linux machine with no cloud account. |
| **Two app replicas behind HAProxy** | Shows load balancing and high availability: if one container stops, users are not affected. |
| **HAProxy** as the load balancer | It has **active health checks** built in (free): it calls `/health` on each app every 5 seconds and removes a failed app from rotation before user requests reach it. Open-source Nginx only detects a failed server after a real request fails. |
| **`leastconn` load balancing** instead of round robin | Each request goes to the least busy app container, so a slow container gets fewer new requests. High availability comes from the two replicas, the health checks and the retries (`retries`, `option redispatch`), not from this setting. |
| **Docker DNS resolver** in HAProxy (`resolvers docker`) | HAProxy re-resolves `app1` / `app2` every 10 seconds, so it follows a container that was recreated with a new IP address. |
| **Health checks** on MongoDB and the app, plus `depends_on: service_healthy` | Containers start in the right order: MongoDB, then the apps, then HAProxy. Each waits until the previous one is really ready, not only started. |
| **Two separate networks** | Network segmentation. The public entry point (HAProxy) has no path to the database. |
| **Alpine-based images** | Smaller images, faster pulls and a smaller attack surface. |
| **Dependencies copied before the code** in the Dockerfile | Docker caches the `npm ci` layer, so rebuilding after a code change is fast. |
| **Non-root user** (`USER node`) in the app container | Security best practice. |
| **Configuration through environment variables** | The same image works in every environment (12-factor app). |
| **Seed script in `docker-entrypoint-initdb.d`** | Uses MongoDB's built-in mechanism. It runs only on the first start, so restarts never duplicate data. |

---

## Troubleshooting

| Problem | Solution |
|---|---|
| `address already in use` on port 8088 | Run with another port: `APP_PORT=9090 ./scripts/deploy.sh` |
| `docker: unknown command: docker compose` | Install the Compose plugin (see [Prerequisites](#prerequisites)) |
| `permission denied` when running Docker | Add your user to the docker group: `sudo usermod -aG docker $USER`, then log out and in again |
| `Permission denied` when running a script | `chmod +x scripts/*.sh` |
| The page shows `Database error` | Check the logs: `docker compose logs mongo app1 app2` |
| `503 Service Unavailable` from the load balancer | HAProxy marked both apps as DOWN. Check `docker compose ps` and `docker logs apples-haproxy` |

---

## Possible improvements

- **MongoDB authentication** with credentials kept in a `.env` file or a secrets manager (left out to keep the exercise simple).
- **HTTPS** on HAProxy with a TLS certificate.
- **A deeper `/health` check**: also ping MongoDB, so the health checks mark an app unhealthy when it cannot reach the database (today `/health` only shows that the Node.js process is running).
- **Continuous deployment to the cloud**: extend the pipeline with a third job that deploys the published image to a server (for example AWS EC2 or EKS, provisioned with Terraform).
- **Static checks in the pipeline**: ShellCheck for the scripts and Hadolint for the Dockerfile.
- **Monitoring** with Prometheus and Grafana.
- **Kubernetes manifests** instead of Compose, for real scaling.

---

## Use of AI

As requested in the exercise instructions: I used **Claude** (Anthropic) as an AI assistant while building this project. It helped me plan the architecture, write and review the code, and debug issues during development (for example, finding that ports 80 and 8080 were already taken on my machine). I reviewed and ran every part myself and can explain each design decision.

---

**Author:** Yoav Vaknin · [GitHub](https://github.com/yoav31) · [LinkedIn](https://www.linkedin.com/in/yoav-vaknin-6b872a242/)
