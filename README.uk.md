# DigitalOcean Droplet + WordPress/MariaDB/Nginx у Docker + Certbot TLS + Cloudflare DNS

[English](README.md)

> Нарешті разом

## Початок

1. Створи API-токени DigitalOcean і Cloudflare
1. Створи `tf/.env` з `tf/.env.example` і заповни значення
1. Створи `tf/sites.yml` з `tf/sites.yml.example` і заповни значення
1. Створи `hosts/<hostname>.yml` з `hosts/hostname.yml.example`

Змінні передаються в OpenTofu через змінні середовища `TF_VAR_*`. Кореневий Taskfile сам читає `tf/.env`. Завжди викликай `task`, а не `tofu` напряму.

### 1. Створення інфраструктури

```shell
task tf:init tf:plan tf:apply
```

Після apply впиши IP нового дроплета в `hosts/<hostname>.yml`.

cloud-init оновить пакети, увімкне SSH на порту 4444 і перезавантажить машину. Дочекайся завершення і перевір SSH:

```shell
ssh -p 4444 <username>@<droplet_ip_address>
```

### 2. Налаштування сервера

```shell
ansible/run-playbook.bash --config hosts/<hostname>.yml
```

Ansible встановить пакети, налаштує UFW, переведе SSH і fail2ban на порт 4444, підготує середовище користувача (zsh, Oh My Zsh, Atuin), встановить Docker і розгорне WordPress. Кожен сайт з `tf/sites.yml` отримує базу, адміністратора, постійні посилання і тему, якщо задано `theme_repo`. Стек стартує з самопідписаним сертифікатом на 30 днів. Типовий розмір дроплета — `s-1vcpu-2gb`.

### 3. TLS

Плейбук випускає справжній сертифікат Let's Encrypt після встановлення WordPress. Самопідписаний файл потрібен лише щоб nginx зміг стартувати, і перед Certbot він видаляється. Оновлення сертифіката йде кожні 12 годин у контейнері certbot.

Щоб перевипустити вручну:

```shell
ssh -p 4444 <username>@<droplet_ip_address>
~/stuff/issue-certs.bash --production
```

`~/stuff/issue-certs.bash` без `--production` запитує тестовий сертифікат. Повторний запуск нічого не робить, якщо сертифікат уже відповідає цьому режиму.

### 4. Перенесення з наявного хоста (необов'язково)

```shell
scripts/migrate-databases.bash --config hosts/<hostname>.yml --from <user@old-host> --from-port <port> [--from-sudo]
scripts/migrate-wordpress.bash --config hosts/<hostname>.yml --from <user@old-host> --from-port <port> [--from-sudo]
```

Додай `--from-sudo`, якщо команди Docker на джерелі потребують sudo.

`migrate-databases.bash` знімає і відновлює кожну базу MariaDB. `migrate-wordpress.bash` читає сайти з `tf/sites.yml`, розгортає теми і додатковий вміст з GitHub, потім переносить `wp-content/uploads/` і каталоги з `webroot_dirs` через tar між хостами. Користувачі бази створюються лише тоді, коли том MariaDB ще порожній.

## Обслуговування

```shell
## Примусово перестворити запущені контейнери Docker
cd ~/stuff/docker && docker compose up -d --force-recreate
```

## Токени й імена

Підготуй це до першої команди `task`. Репозиторій не створює зону Cloudflare і не створює проєкт DigitalOcean.

DigitalOcean: API → Tokens → Generate New Token з правом запису. Спочатку створи проєкт у панелі. `TF_VAR_project` має збігатися з точною назвою цього проєкту.

Cloudflare: My Profile → API Tokens → Create Token → шаблон Edit zone DNS, обмежений цією однією зоною. Зона вже має існувати. Записи лишай лише DNS (сіра хмарка). Проксований запис (помаранчева хмарка) блокує перевірку HTTP-01.

SSH: у `TF_VAR_public_ssh_key` один рядок публічного ключа, що починається з `ssh-ed25519` або `ssh-rsa`. Прочитай його командою `ssh-keygen -y -f ~/.ssh/id_ed25519` або з файлу `.pub`. Приватний ключ лишається на машині, з якої запускається Ansible. Вхід лише по ключу, порт 4444.

У `tf/sites.yml` потрібні `email_address`, `mysql_root_password` і щонайменше один сайт. Ключ сайту починається з малої літери, далі лише літери, цифри і підкреслення. `db_user` складається з літер, цифр і підкреслень. Ім'я дроплета і домен кожного сайту мають бути різними: кожне отримує власний A-запис. Обидва імені не повинні вже існувати в зоні. Зона — це ім'я без першої мітки (`demo.example.com` використовує зону `example.com`). Таке розбиття хибне для суфіксів з кількох міток, наприклад `co.uk`.

`hosts/<hostname>.yml` заповнюється після apply: публічний IP дроплета, порт `4444` і той самий користувач, що в `TF_VAR_username`.

## Запуск

З копії репозиторія з переносами рядків Unix (Linux, macOS або WSL), де встановлені `task`, OpenTofu, `ansible-playbook` і mikefarah `yq`:

```shell
task tf:init tf:plan tf:apply
```

Впиши новий IP у `hosts/<hostname>.yml`. cloud-init оновлює пакети і перезавантажує машину, тож SSH на порту 4444 може кілька хвилин відповідати відмовою. Коли `ssh -p 4444 <username>@<ip>` відповідає, запусти:

```shell
ansible/run-playbook.bash --config hosts/<hostname>.yml
```

`task` читає `tf/.env`. Виклик `tofu` напряму без змінних `TF_VAR_*` завершиться помилкою. Щоб видалити дроплет і A-записи, створені цим state:

```shell
task tf:destroy
```

State локальний і в gitignore. Видаляй з тієї ж машини, де був apply, або збережи копію `tf/terraform.tfstate`.

## Що ще може зламатись

- Ім'я дроплета або домен сайту вже має DNS-запис. `allow_overwrite` дорівнює false, але Cloudflare все одно приймає другий A-запис. Трафік тоді ділиться між старою адресою і дроплетом. Перевір зону перед apply. Не використовуй корінь зони, `www` і будь-яке ім'я, на якому вже працює сайт.
- Ansible запущений до завершення cloud-init. Дочекайся SSH на порту 4444. Порт 22 закритий навмисно.
- У файлі hosts застарілий IP, або запис Cloudflare проксований. Випуск сертифіката йде всередині плейбука і потребує, щоб ім'я вказувало на цей дроплет по порту 80.
- Ліміт Let's Encrypt на повторні сертифікати. Багато перестворень одного імені за тиждень зриває видачу. Наступний запуск плейбука пропускає сертифікат, який уже дійсний для цього імені.
- Зміни `user_data` (SSH-ключ, користувач, ім'я хоста, часовий пояс) замінюють дроплет і його IP. Онови `hosts/<hostname>.yml` перед повторним Ansible.
- Користувачі бази створюються лише поки том MariaDB порожній. Зміна пароля в `sites.yml` після цього не змінює наявну базу.
- Репозиторій теми без `style.css` в корені не встановиться.
- Копія на Windows з CRLF ламає `run-playbook.bash` помилкою `bash\r: No such file or directory`. Запускай з копії з переносами Unix.
- Якщо прибрати `TF_VAR_droplet_backups`, бекапи вмикаються. У файлі-прикладі вони вимкнені.
