# DigitalOcean Droplet + WordPress/MariaDB/Nginx in Docker + Certbot TLS + Cloudflare DNS

[Українською](README.uk.md)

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

## Tokens and names

Create these before the first `task` command. The repo does not create the Cloudflare zone or the DigitalOcean project.

DigitalOcean: API → Tokens → Generate New Token, with write access. In the control panel, create a project first. `TF_VAR_project` must be that project's exact name.

Cloudflare: My Profile → API Tokens → Create Token → use the "Edit zone DNS" template, limited to this one zone. The zone must already exist. Leave records DNS-only. An orange-cloud (proxied) record blocks the HTTP-01 challenge.

SSH: put the public key in `TF_VAR_public_ssh_key`, one line starting with `ssh-ed25519` or `ssh-rsa`. Read it with `ssh-keygen -y -f ~/.ssh/id_ed25519` or from the `.pub` file. The private key stays on the machine that runs Ansible. Login is key-only, on port 4444.

`tf/sites.yml` needs `email_address`, `mysql_root_password`, and at least one site. A site key starts with a lowercase letter and then uses only letters, digits, and underscores. `db_user` is letters, digits, and underscores. The droplet hostname and every site domain must be different names: each one gets its own A record. Both must be names that do not already exist in the zone. The zone is the name with the first label removed (`demo.example.com` uses zone `example.com`). That split is wrong for multi-label suffixes such as `co.uk`.

`hosts/<hostname>.yml` is filled in after apply, with the droplet's public IP, port `4444`, and the same username as `TF_VAR_username`.

## Run

From a checkout with Unix line endings (Linux, macOS, or WSL), with `task`, OpenTofu, `ansible-playbook`, and mikefarah `yq` installed:

```shell
task tf:init tf:plan tf:apply
```

Write the new IP into `hosts/<hostname>.yml`. cloud-init upgrades packages and reboots, so SSH on port 4444 can stay refused for several minutes. When `ssh -p 4444 <username>@<ip>` answers, run:

```shell
ansible/run-playbook.bash --config hosts/<hostname>.yml
```

`task` reads `tf/.env`. Invoking `tofu` directly without those `TF_VAR_*` variables fails. To remove the droplet and the A records this state created:

```shell
task tf:destroy
```

State is local and gitignored. Destroy from the same machine that applied, or keep a copy of `tf/terraform.tfstate`.

## What can still fail

- The hostname or a site domain already has a DNS record. `allow_overwrite` is false, but Cloudflare still accepts a second A record. Traffic then splits between the old address and the droplet. Check the zone before apply. Do not reuse the apex, `www`, or any name that already serves a site.
- Ansible starts before cloud-init finishes. Wait until SSH on port 4444 works. Port 22 is closed on purpose.
- The hosts file has a stale IP, or the Cloudflare record is proxied. Certificate issuance runs inside the playbook and needs the name to resolve to this droplet on port 80.
- Let's Encrypt's duplicate-certificate limit. Recreating the same hostname many times in one week fails issuance. A later playbook run skips a certificate that is already valid for that name.
- `user_data` changes (SSH key, username, hostname, timezone) replace the droplet and its IP. Update `hosts/<hostname>.yml` before running Ansible again.
- Database users are created only while the MariaDB volume is empty. Editing a password in `sites.yml` afterwards does not change the existing database.
- A theme repo whose root has no `style.css` fails theme install.
- A Windows checkout with CRLF makes `run-playbook.bash` fail with `bash\r: No such file or directory`. Run it from a Unix checkout.
- Omitting `TF_VAR_droplet_backups` turns backups on. The example file sets it to false.
