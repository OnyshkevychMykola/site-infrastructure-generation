# DigitalOcean Droplet + WordPress/MariaDB/Nginx in Docker + Certbot TLS + Cloudflare DNS

> Together at last

## Getting started

1. Generate your DigitalOcean and Cloudflare API tokens
1. Create `tf/.env` from `tf/.env.example` and fill in values
1. Create `tf/sites.yml` from `tf/sites.yml.example` and fill in values
1. Create `hosts/<hostname>.yml` from `hosts/hostname.yml.example`

Variables are passed to OpenTofu via `TF_VAR_*` environment variables. The root Taskfile loads `tf/.env` automatically — always use `task` rather than invoking `tofu` directly.

### 1. Provision infrastructure

```shell
task tf:init tf:plan tf:apply
```

Once apply completes, add the new droplet IP to `hosts/<hostname>.yml`.

cloud-init will upgrade packages, harden SSH (port 4444), and reboot. Wait for it to finish, then confirm SSH is available:

```shell
ssh -p 4444 <username>@<droplet_ip_address>
```

### 2. Provision the server

```shell
ansible/run-playbook.bash --config hosts/<hostname>.yml
```

Ansible will install packages, configure UFW, point SSH and fail2ban at port 4444, set up the user environment (zsh, Oh My Zsh, Atuin), install Docker, and deploy the WordPress stack. Each site in `tf/sites.yml` gets a database, an admin user, permalinks, and its theme when `theme_repo` is set. The stack starts with a 30-day self-signed placeholder cert. The default droplet size is `s-1vcpu-2gb`.

### 3. TLS

The playbook issues a real Let's Encrypt certificate after WordPress is installed. A self-signed file is used only so nginx can start, and it is removed before Certbot runs. Renewal runs every 12 hours in the certbot container.

To reissue manually:

```shell
ssh -p 4444 <username>@<droplet_ip_address>
~/stuff/issue-certs.bash --production
```

`~/stuff/issue-certs.bash` without `--production` requests a staging certificate. A second run does nothing when the certificate already matches that mode.

### 4. Migrate from an existing host (optional)

```shell
scripts/migrate-databases.bash --config hosts/<hostname>.yml --from <user@old-host> --from-port <port> [--from-sudo]
scripts/migrate-wordpress.bash --config hosts/<hostname>.yml --from <user@old-host> --from-port <port> [--from-sudo]
```

Pass `--from-sudo` if Docker commands on the source host require sudo.

`migrate-databases.bash` dumps and restores each MariaDB database. `migrate-wordpress.bash` reads sites from `tf/sites.yml`, deploys themes and additional content from GitHub, then migrates `wp-content/uploads/` and any `webroot_dirs` via tar pipe between hosts. Database users are created only the first time the MariaDB volume is empty.

## Maintenance

```shell
## Force-recreate your deployed Docker containers
cd ~/stuff/docker && docker compose up -d --force-recreate
```

## Destroying what you've made

```shell
task tf:destroy
```
