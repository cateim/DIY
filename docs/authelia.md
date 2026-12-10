# 🔐 Authelia + lldap (login SSO para usuários ilimitados)

Um **provedor de identidade (IdP) self-hosted**: o **Authelia** faz o login (e MFA opcional) e o **lldap** é o diretório de usuários com **UI web** (criar/remover usuários e grupos). Juntos com o **[Caddy](./caddy.md)**, eles protegem qualquer app via _forward-auth_ — **um login só** cobre todos os `*.selflabs.org` (SSO), com **usuários ilimitados** e sem depender do login pago de nenhum app.

> ℹ️ É o "cérebro de identidade". A metade "porteiro de rota" (o Caddy que chama o Authelia) está em **[caddy](./caddy.md)**. Suba **esta** stack primeiro.

**Pré-requisito:** Docker + Portainer ([./portainer-debian.md](./portainer-debian.md)).

A stack pronta está em [`assets/stacks/authelia.yml`](../assets/stacks/authelia.yml) e a config do Authelia em [`assets/configs/authelia.yml`](../assets/configs/authelia.yml).

## Componentes

| Serviço      | Papel                               | Portas (internas, sem host) |
| :----------- | :---------------------------------- | :-------------------------- |
| `lldap`      | diretório LDAP + UI web de usuários | `3890` (LDAP), `17170` (UI) |
| `authelia`   | login, sessão, políticas, MFA       | `9091` (API/authz)          |
| `auth-redis` | guarda as sessões do Authelia       | `6379`                      |

`lldap` e `authelia` ficam só na rede `auth-net` (não na `caddy-net` dos apps): só o Caddy os alcança. O `auth-redis` fica ainda mais fechado, na rede interna `auth-redis-net`, onde só o `authelia` entra: a chave de cada sessão no Redis é o próprio valor do cookie, então quem lê o Redis entra como qualquer usuário logado, já com 2FA. Por isso ele não tem senha: o único container que alcança a porta é o Authelia, que já guarda todos os segredos.

## Parte 1: Rede e pastas (via SSH, uma vez)

```bash
docker network create auth-net
sudo mkdir -p /srv/authelia/{config,lldap,redis}
sudo chown -R 1000:1000 /srv/authelia
```

Grave a config em `/srv/authelia/config/configuration.yml` (conteúdo de [`assets/configs/authelia.yml`](../assets/configs/authelia.yml)). Troque `selflabs.org` pelo seu domínio em **todo** o arquivo.

## Parte 2: Segredos

Gere cada valor no próprio host e preencha na aba **Environment variables** do Portainer (ou num `.env` via SSH — **nunca** faça commit dos valores):

```bash
# Authelia
openssl rand -hex 64   # AUTHELIA_SESSION_SECRET
openssl rand -hex 32   # AUTHELIA_STORAGE_ENCRYPTION_KEY      (>= 20 chars; FAÇA BACKUP)
openssl rand -hex 64   # AUTHELIA_IDENTITY_VALIDATION_RESET_PASSWORD_JWT_SECRET
openssl rand -hex 24   # AUTHELIA_AUTHENTICATION_BACKEND_LDAP_PASSWORD  (senha de bind)

# lldap
openssl rand -hex 32     # LLDAP_JWT_SECRET
openssl rand -base64 36  # LLDAP_KEY_SEED           (GERE UMA VEZ, FAÇA BACKUP, não rotacione)
openssl rand -hex 24     # LLDAP_LDAP_ADMIN_PASSWORD (senha do admin do lldap)
```

O **8º segredo** não é gerado — é a **API key do Resend** (para o SMTP do Authelia, ver [Parte 5](#parte-5-e-mail-smtp-via-resend-e-2fa-totp)):

```text
AUTHELIA_NOTIFIER_SMTP_PASSWORD = sua API key `re_...` do painel do Resend
```

> 💾 `AUTHELIA_STORAGE_ENCRYPTION_KEY` e `LLDAP_KEY_SEED` criptografam dados persistidos (TOTP/WebAuthn, segredos). Se perder/trocar, o que está criptografado é **irrecuperável**. Faça backup junto com `/srv/authelia`.

## Parte 3: Deploy no Portainer

1. Portainer → **Stacks** → **Add Stack** → Nome: `authelia`.
2. Cole o YAML de [`assets/stacks/authelia.yml`](../assets/stacks/authelia.yml).
3. Preencha as **8** variáveis da Parte 2 em **Environment variables** (7 geradas + a API key do Resend).
4. **Deploy**. Ordem de subida: `lldap` e `auth-redis` (ficam _healthy_) → `authelia`.

## Parte 4: Bootstrap — criar o bind do Authelia e seu usuário

No 1º boot o lldap cria sozinho `ou=people`, `ou=groups` e o super-admin `admin` (senha = `LLDAP_LDAP_ADMIN_PASSWORD`).

> ⚠️ **Ovo e galinha:** `users.selflabs.org` já é protegido pelo Authelia, mas o Authelia só sobe se conseguir dar bind como `uid=authelia` — que **ainda não existe**. Então o 1º acesso à UI precisa passar **por fora do Authelia**. Use o caminho A:
>
> - **A (recomendado):** acesse a UI do lldap sem passar pelo Authelia. Se a stack está em modo **Git** (não dá pra editar o compose no Portainer), faça um túnel SSH direto pro IP do container na rede docker:
>   ```bash
>   # no host:
>   docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' lldap   # ex.: 172.23.0.2
>   # no seu PC (troque o IP e o <host> do seu ~/.ssh/config):
>   ssh -L 17170:172.23.0.2:17170 <host>     # depois abra http://localhost:17170
>   ```
>   Alternativa (se o compose for editável): adicione `ports: ["127.0.0.1:17170:17170"]` ao serviço `lldap` e redeploy.
> - ~~**B:** trocar a regra de `users.` para `bypass`~~ — **não funciona neste caso.** O Authelia falha no _startup check_ do backend LDAP (o bind da conta `authelia`) e **morre antes** de avaliar o `access_control`, então nenhum `bypass` tem efeito enquanto a conta não existir. Só o caminho A resolve.

Logado como `admin` na UI do lldap:

1. **Crie o usuário de bind do Authelia:**
   - User ID: `authelia` (vira `uid=authelia,ou=people,dc=selflabs,dc=org`).
   - Senha: **exatamente** o valor de `AUTHELIA_AUTHENTICATION_BACKEND_LDAP_PASSWORD` (tem que bater, senão ninguém loga).
   - Grupo: **`lldap_strict_readonly`** (só leitura — suficiente para autenticar). **Mas** se quiser **reset de senha self-service** pelo portal do Authelia, use **`lldap_password_manager`** — o Authelia precisa de permissão de **escrita** para gravar a nova senha (readonly não reseta). Ver [Parte 5](#parte-5-e-mail-smtp-via-resend-e-2fa-totp).
2. **Crie o seu usuário** (ex.: `gustavo`): defina e-mail e uma senha forte.
   - (Opcional) crie um grupo `admins` e coloque seu usuário, para restringir apps com `subject: ['group:admins']` numa regra do Authelia.
3. **Reverta o bootstrap:** remova o `ports` temporário (ou feche o túnel SSH) e redeploy. O Authelia passa a dar bind e sobe.

## Parte 5: E-mail (SMTP via Resend) e 2FA (TOTP)

O notifier do Authelia usa **SMTP** (Resend) — é o que entrega os **links de reset de senha** e os **códigos de verificação** para registrar 2FA. A config está em [`authelia.yml`](../assets/configs/authelia.yml) (bloco `notifier.smtp`); a senha é a env `AUTHELIA_NOTIFIER_SMTP_PASSWORD` (API key `re_...` do Resend).

> ⚠️ O `sender` (`no-reply@selflabs.org`) tem de ser de um **domínio verificado** no Resend → _Domains_ (verde). Remetente não verificado é recusado. O `startup_check` do SMTP fica **desligado** de propósito (alguns relays recusam o probe e derrubariam o Authelia) — teste o envio no 1º uso real.

**2FA (TOTP):** as regras de `access_control` em `two_factor` exigem um segundo fator. No 1º acesso a um app protegido, o Authelia manda registrar um autenticador (Google Authenticator, Aegis, 2FAS…) no portal `auth.selflabs.org` — o **código de verificação do registro chega por e-mail** (por isso o SMTP vem antes). Depois, cada login pede a senha do lldap **+** o código TOTP.

> ℹ️ **Reset self-service** exige a conta `authelia` em **`lldap_password_manager`** (ver [Parte 4](#parte-4-bootstrap--criar-o-bind-do-authelia-e-seu-usuário)). Mantendo-a só-leitura, o reset é feito por **você (admin)** na UI do lldap.

**Testar:** peça um reset no portal (ou registre um 2FA) e confira a chegada. Se não vier: painel do Resend → _Emails_, e `docker logs authelia 2>&1 | grep -i smtp`.

## Parte 6: Como a proteção funciona

1. Cloudflare Tunnel → cloudflared → Caddy. O Caddy casa `pdf.selflabs.org`, faz `import authelia` → subrequest a `authelia:9091 /api/authz/forward-auth`.
2. Sem sessão válida, o Authelia responde **302** para `https://auth.selflabs.org`; você loga com as credenciais do lldap.
3. No sucesso, grava o cookie `authelia_session` no domínio-pai `selflabs.org`; o Caddy recebe 2xx, copia `Remote-User/Groups/Name/Email` e faz o proxy para o app.
4. Como o cookie é do domínio-pai, **um login cobre todos os subdomínios** (`pdf`, `users`, `auth`).
5. Quem abre `https://auth.selflabs.org` direto (sem vir de um app) cai, depois do login, no `default_redirection_url`: a landing `https://selflabs.org`.

**Tempo de sessão** (bloco `session.cookies`): `inactivity: 1h` (tempo parado sem nenhuma requisição) e `expiration: 12h` (teto absoluto, mesmo com uso). Valem para **todos** os apps, porque o cookie é um só; não existe prazo próprio por subdomínio. Para um painel que fica aberto o dia todo (como o `monitor.`), marque **Lembrar-me** no login: a sessão passa a durar o `remember_me` (1 mês) e deixa de cair por inatividade.

**Onde a sessão fica** (bloco `session.redis`): no container `auth-redis`, com o `dump.rdb` em `/srv/authelia/redis`. Um restart ou recriação do Authelia (redeploy, update de imagem, reboot) não desloga ninguém.

> ⚠️ Antes do Redis, a sessão vivia na memória do Authelia, e cada recriação do container deslogava todo mundo, inclusive quem marcou **Lembrar-me**. A stack vem do repositório pelo webhook do Portainer, e cada push recriava o Authelia: foram 3 logouts só em 06/11/2026. Para conferir se é isso, compare a hora dos pushes com `sudo docker logs portainer 2>&1 | grep "Container authelia"`.
>
> **Migrando uma instalação sem Redis:** crie `/srv/authelia/redis` (Parte 1), faça o deploy da stack nova e só **depois** grave o `configuration.yml` com o bloco `session.redis` em `/srv/authelia/config/` e rode `docker restart authelia`. Na ordem inversa, o Authelia procura um Redis que ainda não existe. A troca desloga todo mundo uma última vez.

## Parte 6.1: Marca e tema do portal

O portal (`auth.selflabs.org`) usa o tema automático e a marca Self-Labs. O Authelia não aceita CSS próprio nem uma aparência por site: são só o tema, a logo e o favicon, os mesmos para todos os apps protegidos.

1. Copie [`assets/configs/authelia-assets/`](../assets/configs/authelia-assets/) para o host (os nomes `logo.png` e `favicon.ico` são os que o Authelia procura):

   ```bash
   sudo install -d -m 755 /srv/authelia/config/assets
   sudo install -m 644 logo.png favicon.ico /srv/authelia/config/assets/
   ```

2. Na config, `theme: 'auto'` no topo e `asset_path: '/config/assets/'` dentro de `server:` (já estão em [`assets/configs/authelia.yml`](../assets/configs/authelia.yml)).
3. Valide e reinicie:

   ```bash
   docker exec authelia authelia validate-config --config /config/configuration.yml
   docker restart authelia
   ```

> ℹ️ O restart não desloga ninguém: as sessões ficam no `auth-redis` (Parte 6).

A `logo.png` é o logo da Self-Labs (digital e escrita) em fundo transparente, 512x512, gerado a partir do `selflabs.svg` sem o retângulo de fundo, para servir ao tema claro e ao escuro: um fundo opaco apareceria como um quadrado num dos dois. No claro, as cores da marca ficam mais suaves, mas a digital continua legível.

## Parte 7: Proteger outro app

Adicione uma regra em `access_control` na config (`one_factor` = só senha, ou `two_factor` = senha + TOTP) e um bloco `import authelia` no Caddyfile — passo a passo em **[caddy → Parte 4](./caddy.md#parte-4-proteger-um-app-novo-o-reuso)**.

## Parte 7.1: Login de apps por OpenID Connect (OIDC)

O forward-auth só protege o que passa pelo Caddy. Um app que roda fora dele, como o **painel de pedidos de café** (`cafe.selflabs.org/admin`, um Worker da Cloudflare do repositório `cateim/cafe`), usa o Authelia como **provedor OpenID Connect**: o app manda o usuário para `auth.selflabs.org`, o Authelia faz o login com a mesma senha do lldap e o mesmo TOTP, e devolve quem entrou e os grupos.

O bloco `identity_providers.oidc` de [`authelia.yml`](../assets/configs/authelia.yml) já traz o cliente `cafe`: público, com PKCE (não existe `client_secret` para guardar no app), consentimento implícito e a política `cafe-admin`, que só deixa entrar quem está no grupo `cafe-admin` do lldap, sempre com senha + TOTP. O app confere o grupo de novo do lado dele.

### 1. Segredos do provedor (via SSH, uma vez)

O provedor tem dois segredos próprios, a chave RSA que assina os tokens e o `hmac_secret`. Eles ficam em arquivos dentro do volume do Authelia, lidos pelo filtro `template` (`{{ secret "..." }}`):

```bash
sudo install -d -m 700 -o 1000 -g 1000 /srv/authelia/config/secrets
sudo openssl genrsa -out /srv/authelia/config/secrets/oidc-jwks.pem 2048
openssl rand -hex 64 | sudo tee /srv/authelia/config/secrets/oidc-hmac >/dev/null
sudo chown 1000:1000 /srv/authelia/config/secrets/*
sudo chmod 600 /srv/authelia/config/secrets/*
```

> 💾 Os dois arquivos entram no backup de `/srv/authelia`. Perder a chave RSA só obriga os apps a logar de novo; não há dado cifrado com ela.

### 2. Ligar o filtro `template` (stack)

A stack de [`authelia.yml`](../assets/stacks/authelia.yml) tem `X_AUTHELIA_CONFIG_FILTERS: "template"` no `authelia`. Faça o redeploy da stack **antes** de gravar o config novo: com o filtro ligado, o config antigo (sem `{{ }}`) continua subindo igual, mas o config novo sem o filtro derruba o Authelia.

### 3. Gravar o config e validar

Grave o [`authelia.yml`](../assets/configs/authelia.yml) atualizado em `/srv/authelia/config/configuration.yml`, valide e reinicie:

```bash
docker exec authelia authelia validate-config --config /config/configuration.yml
docker restart authelia
curl -s https://auth.selflabs.org/.well-known/openid-configuration | head -c 300; echo
```

O `validate-config` precisa responder `Configuration parsed and loaded successfully without errors.`; se acusar erro, **não** reinicie (o Authelia em execução segue com o config antigo na memória). O `curl` final deve mostrar `"issuer":"https://auth.selflabs.org"`.

> ⚠️ Um erro aqui derruba o login de **todos** os `*.selflabs.org`. Guarde uma cópia do `configuration.yml` anterior antes de sobrescrever (`sudo cp configuration.yml configuration.yml.bak`) para voltar em segundos.

### 4. Quem entra no painel do café (lldap)

Em `https://users.selflabs.org`:

1. Crie o grupo **`cafe-admin`**.
2. Crie os usuários que faltam (e-mail real, senha inicial forte). No primeiro acesso, cada um registra o TOTP no portal; o código de registro chega por e-mail (Parte 5).
3. Ponha no grupo `cafe-admin` quem administra os pedidos.

Para tirar alguém, basta removê-lo do grupo. A sessão do painel dura até 12 h; para derrubar todas na hora, apague a linha `sessao_hmac` da tabela `segredos` no D1 do café.

### 5. Testar

Abra `https://cafe.selflabs.org/admin/` numa janela anônima: deve ir para `auth.selflabs.org`, pedir senha e TOTP e voltar ao painel com o seu e-mail no topo. Um usuário fora do grupo cai na página "Sem permissão" do próprio café.

## Parte 8: Atualizar e backup

- **Atualizar:** Portainer → stack `authelia` → **Re-pull image and redeploy**. As três imagens são rolling (`authelia:latest`, `lldap:stable` e `redis:8-alpine`), e o redeploy comum reaproveita o cache sem baixar versão nova. Se um salto de versão quebrar a configuração, fixe a tag anterior (ex.: `:4.39`) na stack, redeploy, e volte para `:latest` depois de ajustar a config.
- **Backup:** `/srv/authelia` (SQLite do Authelia + `users.db` do lldap + config + `secrets/` do OIDC + `dump.rdb` das sessões) **+** os 8 segredos. Restaurar os dois recompõe tudo. Sem o `dump.rdb`, o único efeito é pedir login de novo.

## Troubleshooting

| Sintoma                                 | Causa provável                                                    | Correção                                                                                                                                                          |
| :-------------------------------------- | :---------------------------------------------------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Ninguém consegue logar                  | Senha de bind divergente                                          | `AUTHELIA_AUTHENTICATION_BACKEND_LDAP_PASSWORD` **=** senha do usuário `authelia` no lldap                                                                        |
| Loop de redirect                        | `X-Forwarded-Proto` errado                                        | Ver [caddy → Troubleshooting](./caddy.md#troubleshooting) (trusted_proxies no Caddy)                                                                              |
| Authelia não sobe                       | `authelia_url` não é subdomínio HTTPS do cookie, ou falta segredo | `authelia_url: https://auth.selflabs.org`; confira as 4 envs `AUTHELIA_*`                                                                                         |
| Não consigo abrir `users.` no 1º acesso | Ovo e galinha                                                     | Use o **caminho A** da Parte 4 (túnel SSH direto pro IP do container). O caminho `bypass` NÃO serve: o Authelia morre no startup check antes de avaliar as regras |
| E-mail (reset/2FA) não chega            | Domínio do `sender` não verificado no Resend, ou API key errada   | `sender` num domínio verde no Resend; `AUTHELIA_NOTIFIER_SMTP_PASSWORD` = API key `re_...`; `docker logs authelia 2>&1 \| grep -i smtp`                           |
| Reset de senha falha (sem permissão)    | Conta `authelia` é `lldap_strict_readonly`                        | Mova a `authelia` para `lldap_password_manager` na UI do lldap (ou resete você mesmo como admin)                                                                  |
| 2FA não registra                        | SMTP não entrega o código de verificação                          | Ver a linha de e-mail acima — sem SMTP não há como registrar o TOTP                                                                                               |
| Authelia não sobe depois do bloco OIDC | Filtro `template` desligado, ou arquivo em `/config/secrets` ilegível | Confira `X_AUTHELIA_CONFIG_FILTERS=template` na stack e `chown 1000:1000` + `chmod 600` nos dois arquivos; volte o `configuration.yml.bak` enquanto corrige |
| Painel do café: "Sem permissão" | Usuário fora do grupo `cafe-admin` | Ponha o usuário no grupo na UI do lldap e entre de novo |
| Painel do café: "Login recusado" | Política `cafe-admin` negou (sem grupo ou sem TOTP) | Grupo no lldap e TOTP registrado no portal |
| Desloga mesmo com "Lembrar-me"          | Sessão fora do Redis (config sem `session.redis`), ou `dump.rdb` perdido | `docker exec auth-redis redis-cli dbsize` maior que 0 depois de logar; confira o bloco `session.redis` em `/srv/authelia/config/configuration.yml` |
| Authelia não sobe depois do Redis       | `auth-redis` fora do ar ou sem permissão em `/srv/authelia/redis` | `docker logs auth-redis`; `sudo chown -R 1000:1000 /srv/authelia/redis`                                                                                     |

## Notas Importantes

- **SQLite = instância única:** nem Authelia nem lldap escalam para réplicas. Um container de cada.
- **Redis sem Postgres:** sessão no `auth-redis` (sobrevive a restart e redeploy) e storage SQLite.
- **MFA:** `users.` está em `two_factor` (senha + TOTP) e `pdf.` em `one_factor` (só senha) — ajuste por app no `access_control`. O TOTP é registrado no portal; o código de registro chega por e-mail (SMTP, [Parte 5](#parte-5-e-mail-smtp-via-resend-e-2fa-totp)).
- **`admin` do lldap ≠ `authelia`:** o `admin` administra o lldap; o `authelia` é conta de serviço (só-leitura, ou `lldap_password_manager` se quiser reset self-service). Nunca use o `admin` como bind.

## Acessos

| O quê           | Onde                         | Credencial                            |
| :-------------- | :--------------------------- | :------------------------------------ |
| Portal de login | `https://auth.selflabs.org`  | usuário do lldap                      |
| UI de usuários  | `https://users.selflabs.org` | `admin` / `LLDAP_LDAP_ADMIN_PASSWORD` |
| Descoberta OIDC | `https://auth.selflabs.org/.well-known/openid-configuration` | pública |

## Referências

- [Authelia — documentação](https://www.authelia.com/configuration/prologue/introduction/)
- [Authelia — backend LDAP (lldap)](https://www.authelia.com/reference/guides/ldap/)
- [Authelia — provedor OpenID Connect](https://www.authelia.com/configuration/identity-providers/openid-connect/provider/)
- [Authelia — filtro `template` e secrets em arquivo](https://www.authelia.com/configuration/methods/files/)
- [lldap — GitHub](https://github.com/lldap/lldap)
- [Caddy (reverse proxy) — este repo](./caddy.md)
