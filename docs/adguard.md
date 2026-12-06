# 🛡️ AdGuard Home no Home Lab (Orange Pi 5 + Cloudflare Tunnel)

DNS server com bloqueio de ads e trackers para toda a rede, com suporte a DNS-over-HTTPS (DoH) via Cloudflare Tunnel. Funciona tanto na rede local (DNS plain na porta 53) quanto externamente (DoH via `https://adguard.exemplo.com/dns-query`).

## Arquitetura

```
┌─ REDE LOCAL ─────────────────────────────────────────────┐
│                                                          │
│  Roteador (Deco S7) ──► DNS :53 ──► AdGuard (Orange Pi)  │
│  Todos os dispositivos herdam via DHCP                   │
└──────────────────────────────────────────────────────────┘

┌─ EXTERNO (iPhone 4G/5G / Wi-Fi externo) ───────────┐
│                                                    │
│  Perfil .mobileconfig ──► DoH                      │
│  ──► https://adguard.exemplo.com/dns-query         │
│  ──► Cloudflare Edge (TLS termination)             │
│  ──► cloudflared tunnel ──► http://localhost:8084  │
│  ──► AdGuard Home                                  │
└────────────────────────────────────────────────────┘
```

**Portas no host:**

| Porta Host   | Porta Container | Uso                               |
| :----------- | :-------------- | :-------------------------------- |
| `53/tcp+udp` | `53`            | DNS plain (rede local)            |
| `8084/tcp`   | `80`            | Painel Admin + endpoint DoH       |
| `3004/tcp`   | `3000`          | Setup Wizard (só na primeira vez) |

> As portas do **host** (`53`, `8084`, `3004`) podem ser alteradas no `assets/stacks/adguard.yml` se já estiverem em uso. As portas do **container** (lado direito) são fixas e não devem ser modificadas.

---

## 🛠️ Parte 1: Preparação do Host (Debian)

Execute todos os comandos no terminal SSH do servidor.

### 1.1. Desabilitar DNSStubListener do `systemd-resolved`

O `systemd-resolved` escuta na porta 53 no loopback. Precisamos desabilitá-lo para liberar a porta para o AdGuard.

```bash
# Criar override de configuração
sudo mkdir -p /etc/systemd/resolved.conf.d
sudo tee /etc/systemd/resolved.conf.d/adguardhome.conf > /dev/null <<EOF
[Resolve]
DNS=127.0.0.1
DNSStubListener=no
EOF

# Reconfigurar o resolv.conf para usar o resolved sem stub
sudo mv /etc/resolv.conf /etc/resolv.conf.backup
sudo ln -s /run/systemd/resolve/resolv.conf /etc/resolv.conf

# Reiniciar o serviço
sudo systemctl reload-or-restart systemd-resolved
```

Verificar que a porta 53 ficou livre:

```bash
sudo ss -lnp | grep ':53 '
# Não deve aparecer nenhuma linha com 0.0.0.0 ou escuta pública
```

### 📂 1.2. Criar Pastas de Persistência

```bash
sudo mkdir -p /srv/adguard/work
sudo mkdir -p /srv/adguard/conf
```

### 🛡️ 1.3. Liberar Portas no Firewall (se UFW ativo)

```bash
# DNS
sudo ufw allow 53/tcp
sudo ufw allow 53/udp

# Painel Admin
sudo ufw allow 8084/tcp

# Setup Wizard (temporário, só na primeira vez)
sudo ufw allow 3004/tcp

sudo ufw reload
sudo ufw status
```

---

## 📦 Parte 2: Deploy via Portainer

### 2.1. Criar a Stack

No Portainer: **Stacks** > **+ Add Stack**

- **Nome:** `adguard`
- **Editor Web:** Copie o conteúdo do arquivo [`assets/stacks/adguard.yml`](../assets/stacks/adguard.yml) e cole no editor.

Clique em **Deploy the stack**.

---

## ⚙️ Parte 3: Setup Inicial do AdGuard Home

### 3.1. Acessar o Wizard

Abra no navegador: `http://IP_DA_ORANGEPI:3004`

### 3.2. Configurar no Wizard

- **Admin Web Interface:** Porta `80`, escutar em `0.0.0.0`
  > O Docker mapeia isso para `8084` no host - não precisa se preocupar com essa diferença.
- **DNS Server:** Porta `53`, escutar em `0.0.0.0`
- Criar usuário e senha admin

### 3.3. Finalizar

Após o wizard, o painel fica disponível em: `http://IP_DA_ORANGEPI:8084`

---

## 🔐 Parte 4: Habilitar DoH sem TLS (Cloudflare Tunnel)

O AdGuard por padrão só serve o endpoint `/dns-query` quando TLS está configurado nele. Como o Cloudflare Tunnel gerencia o TLS, precisamos ativar o modo "unencrypted DoH" via arquivo de config.

### 4.1. Parar o container e editar o YAML

```bash
docker stop adguardhome
sudo nano /srv/adguard/conf/AdGuardHome.yaml
```

### 4.2. Ajustar a seção `http:` (Habilitar DoH sem criptografia)

Nas versões mais recentes (schema 34+), o AdGuard moveu essa configuração para o topo do arquivo, no bloco `http`.
Procure por `doh:` dentro de `http:` e altere `insecure_enabled` para `true`:

```yaml
http:
  # ...
  doh:
    routes:
      - GET /dns-query
      # ...
    insecure_enabled: true
```

### 4.3. Ajustar a seção `dns:` (adicionar trusted_proxies)

Isso garante que o AdGuard identifique o IP real dos clientes via headers do Cloudflare.

```yaml
dns:
  # ... (manter as configurações existentes e adicionar) ...
  trusted_proxies:
    - 127.0.0.0/8
    - ::1/128
    - 172.16.0.0/12
```

### 4.4. Reiniciar o container

```bash
docker start adguardhome
```

### 4.5. Validar o DoH local

```bash
curl -s "http://localhost:8084/dns-query"
```

Se retornar `Bad Request`, parabéns! 🎉 O DoH está funcionando.
O fato do AdGuard Home responder `Bad Request` prova que o endpoint está ativo e pronto para receber o tráfego da Cloudflare!

### 4.6. Cache otimista e o ruído do RustDesk

Dois ajustes no mesmo `AdGuardHome.yaml`, aplicados em 20/11/2026:

```yaml
dns:
  cache_optimistic: true          # responde do cache vencido (TTL 30 s) e atualiza por trás
querylog:
  ignored:
    - rustdesk.selflabs.org
  ignored_enabled: true
statistics:
  ignored:
    - rustdesk.selflabs.org
  ignored_enabled: true
```

- **Cache otimista:** uma resposta vencida sai na hora (até 12 h depois de vencer), e o AdGuard busca a nova no upstream em paralelo. Corta a espera do upstream nas consultas repetidas.
- **`rustdesk.selflabs.org` fora do Query Log e das estatísticas:** o SelfDesk do próprio homelab (`SelfDesk.service`) consulta o API Server a cada ~17 s, A e AAAA, de 5 mil a 10 mil consultas por dia que chegam como `172.18.0.0` (o host, pela rede do container). É o funcionamento normal do cliente, sem ajuste de intervalo; a consulta continua resolvida, só deixa de encher o log.

---

## 🌐 Parte 5: Configurar o Cloudflare Tunnel

No dashboard do Cloudflare Zero Trust, no tunnel existente (`cloudflared`):

1. Ir em **Networks** > **Tunnels** > selecionar seu tunnel > **Edit**
2. Aba **Public Hostname** > **+ Add a public hostname**:
   - **Subdomain:** `adguard`
   - **Domain:** `exemplo.com`
   - **Service:** `http://localhost:8084`
3. Salvar

O Cloudflare criará o registro DNS automaticamente.

**Resultado:** `https://adguard.exemplo.com` → Painel Admin + endpoint DoH.

---

## 📡 Parte 6: Configurar o Roteador (Deco S7)

Para que TODOS os dispositivos da rede usem o AdGuard automaticamente:

1. Abrir o app **Deco** no celular
2. Ir em **Mais** > **Avançado** > **LAN** (ou **IPv4**)
3. Em **DNS Address**, mudar de Automático para Manual
4. **DNS Primário:** IP da Orange Pi (ex: `192.168.x.x`)
5. **DNS Secundário:** `94.140.14.14` (AdGuard DNS público, que também bloqueia anúncios e rastreadores)
6. Salvar e aguardar

Os dispositivos passam a usar o AdGuard ao renovarem o DHCP (pode forçar desconectando e reconectando ao Wi-Fi).

> ⚠️ **O secundário tem de filtrar também.** Até 20/11/2026 ele era `1.1.1.1`, e o aparelho
> não usa o secundário só quando o primário cai: Android e Windows mandam consultas para os
> dois, e o que ia para o `1.1.1.1` passava sem filtro. Sem secundário, a casa fica sem
> internet sempre que a Orange Pi ou o container caem (reboot, falta de memória, atualização
> da imagem). O AdGuard DNS público (`94.140.14.14`) resolve os dois lados: segura a casa
> quando a Orange Pi cai e bloqueia anúncios com a lista dele. O que vai para ele não passa
> pelas suas regras próprias nem aparece no Query Log. O perfil do iOS (Parte 7.1) só sai do
> caminho em casa quando os DNS da rede são esses dois; se trocar o secundário, mude também
> o `DNSServerAddressMatch` do perfil. Se o Deco também anunciar um DNS IPv6 do provedor,
> ele vaza: com o IPv6 do Deco ligado, confira em **Avançado** > **IPv6** que o DNS não é o
> do provedor.

---

## 📱 Parte 7: Clientes DNS Externos

Para usar o AdGuard fora de casa, configure o DoH nos dispositivos conforme abaixo.

### 🍎 7.1. iOS - Perfil .mobileconfig

Para o iPhone usar DoH em **qualquer rede** (local, 4G, Wi-Fi externo):

Nossa arquitetura terceiriza o TLS para a Cloudflare. Por causa disso, a interface do AdGuard oculta o gerador automático de perfis da Apple. Você deve usar o perfil pronto fornecido neste repositório:

1. Acesse **[cateim.github.io/DIY](https://cateim.github.io/DIY/)** no seu iPhone.
2. Abra o link **obrigatoriamente pelo Safari** e clique em "Instalar Perfil DNS" (outros navegadores farão o download de um arquivo .txt e não acionarão a instalação).
3. Vá em **Ajustes** (Settings) > vai aparecer um aviso "Perfil Baixado" no topo > toque nele e instale.
4. Vá em **Ajustes** > **Geral** > **VPN e Gerenciamento de Dispositivo** > **DNS** e selecione o perfil do AdGuard.

> **Nota sobre redes locais:** O perfil tem uma regra (`OnDemandRules`, `DNSServerAddressMatch`): quando os DNS da rede são só o AdGuard de casa e o AdGuard DNS público da Parte 6 (os dois filtram), o iPhone deixa o DoH e usa o DNS da rede, que já é filtrado. Em qualquer outra rede (4G, Wi-Fi de fora, ou a de casa com outro DNS junto) o DoH continua. Até 20/11/2026 o perfil não tinha essa regra e usava o DoH também em casa; com todos os aparelhos saindo pelo mesmo IP, isso estourava o limite da Parte 8.3. O IP do AdGuard não fica no repositório: o deploy lê a variável `ADGUARD_LAN_IP` (GitHub > **Settings** > **Secrets and variables** > **Actions** > aba **Variables**, no environment `github-pages` ou como variável do repositório) e para com erro se ela faltar. Mudar o perfil só chega ao iPhone quando ele é **instalado de novo** pela página.

> **Nota sobre assinatura:** O perfil é assinado automaticamente pelo GitHub Actions com um certificado self-signed na hora do deploy. O iOS vai exibir "Assinado por Self-Labs DNS Profile" (emissor não verificado pela Apple - esperado para certificados self-signed). Para regenerar o certificado de assinatura, veja a seção [Gerando o Certificado de Assinatura](#gerando-o-certificado-de-assinatura).

---

### 🔐 Gerando o Certificado de Assinatura

O certificado é gerado uma única vez e armazenado como **GitHub Secret** no repositório. O Actions usa esses secrets para assinar o perfil a cada deploy.

**1. Gerar o certificado (Git Bash no Windows):**

```bash
openssl req -x509 -newkey rsa:4096 -keyout sign.key -out sign.crt \
  -days 3650 -nodes -subj "/CN=Self-Labs DNS Profile/O=Self-Labs/C=BR"
```

**2. Adicionar ao GitHub:**

Acesse o repositório → **Settings** → **Secrets and variables** → **Actions** → **New repository secret**:

| Nome       | Conteúdo                       |
| ---------- | ------------------------------ |
| `SIGN_KEY` | conteúdo do arquivo `sign.key` |
| `SIGN_CRT` | conteúdo do arquivo `sign.crt` |

**3. Apagar os arquivos locais** - nunca commite a chave privada:

```bash
rm sign.key sign.crt
```

Após adicionar os secrets, qualquer disparo do workflow irá assinar o perfil automaticamente antes do deploy.

---

### 🤖 7.2. Android - DoH via App

O Android nativo usa DNS-over-TLS (porta 853), que não está mapeada no nosso setup. A alternativa é usar um app que suporte DoH com servidor customizado.

**Opção A - App AdGuard para Android (recomendado)**

1. Instalar o **AdGuard** da Play Store (versão gratuita ou paga)
2. Ir em **Configurações** > **DNS** > **Servidor DNS**
3. Selecionar **Adicionar servidor DNS personalizado**
4. Preencher:
   - **Nome:** `Self-Labs AdGuard`
   - **URL DoH:** `https://adguard.exemplo.com/dns-query`
5. Ativar o servidor criado

**Opção B - App Intra (Google/Jigsaw, gratuito e leve)**

1. Instalar o **Intra** da Play Store
2. Abrir o app e ir em **Configurações** > **Servidor DNS-over-HTTPS**
3. Selecionar **Personalizado** e preencher:
   - `https://adguard.exemplo.com/dns-query`
4. Voltar e ativar o Intra

> O Intra cria uma VPN local no dispositivo para interceptar as consultas DNS e redirecioná-las via DoH. É transparente para os apps.

---

## 🔒 Parte 8: Proteção do Painel Admin (Cloudflare Access)

Com o tunnel ativo, `https://adguard.exemplo.com` expõe o painel admin publicamente. O Cloudflare Access permite exigir autenticação para acessar o painel enquanto mantém o endpoint `/dns-query` público (sem bloqueio).

### 8.1. Criar a Aplicação do DNS (Liberar `/dns-query`)

Como o Cloudflare não permite mais usar `Path` dentro das regras de acesso, precisamos criar **duas aplicações separadas**.

1. Acessar [Cloudflare One](https://dash.cloudflare.com/one)
2. Ir em **Access controls** > **Applications** > **+ Create new application**
3. Selecionar **Self-hosted and private**
4. Em **Destinations / Public hostnames**, preencha:
   - **Subdomain:** `adguard`
   - **Domain:** `exemplo.com`
   - **Path:** `/dns-query`
5. Role até **Access policies** e clique em **Create new policy**:
   - **Policy Name:** `Allow DNS Query`
   - **Action:** `Bypass`
   - Em **Policy rules > Include > Selector is...**, escolha `Everyone`
6. Role até o final da página e salve a aplicação (botão **Save** ou **Create**).

### 8.2. Criar a Aplicação do Painel (Exigir Autenticação)

1. Vá novamente em **Access controls** > **Applications** e crie uma nova aplicação **Self-hosted and private**.
2. Em **Destinations / Public hostnames**, preencha:
   - **Subdomain:** `adguard`
   - **Domain:** `exemplo.com`
   - **Path:** _(deixe totalmente em branco)_
3. Role até **Access policies** e clique em **Create new policy**:
   - **Policy Name:** `Admin Access`
   - **Action:** `Allow`
   - Em **Policy rules > Include > Selector is...**, escolha `Emails` e digite o seu e-mail de acesso (ex: `seu@email.com`).
4. Em **Authentication** (na mesma página):
   - Certifique-se de que um provedor de identidade (como **One-time PIN**) está habilitado.
5. Role até o final e salve a aplicação.

> **Nota:** A Cloudflare processa a aplicação mais específica primeiro. Portanto, o acesso ao `/dns-query` cairá na aplicação de Bypass, e qualquer outro acesso ao subdomínio `adguard` exigirá login.

**Resultado:**

- `https://adguard.exemplo.com/dns-query` → Acesso público (DoH funciona)
- `https://adguard.exemplo.com` → Exige login por e-mail OTP

### 8.3. Limite de requisições no `/dns-query`

O `/dns-query` é público, então a zona limita quantas consultas um mesmo endereço faz:
**Security** > **WAF** > **Rate limiting rules**, mesmo IP e data center, 400 requisições em
10 segundos, depois **Block** por 10 segundos.

> ⚠️ **Não volte para 50.** Até 20/11/2026 o limite era 50, e ele cortava os próprios
> celulares: o perfil do iOS usa DoH até dentro de casa, então desde 17/11 todos os aparelhos
> da casa saem pelo mesmo IP, e o DoH foi de ~500 para ~25 mil consultas por dia. Em 24 h a
> Cloudflare bloqueou pelo menos 1.000 requisições (a consulta devolve no máximo 1.000),
> 23 delas do Intra no Android. Cada bloqueio deixa o aparelho 10 s sem DNS, o que no Android
> parece "o AdGuard não funciona direito". Os bloqueios aparecem em **Security** > **Events**,
> filtrando o host `adguard.selflabs.org` e a origem **Rate limiting rules**.

> ⚠️ O plano Free da Cloudflare tem **uma** regra de rate limiting por zona. Na zona
> `selflabs.org` ela é dividida com os sinais do painel de monitoramento da Hubb
> (`monitor.selflabs.org/api/sinal/*`, desde 15/10/2026), com uma expressão `or`:
>
> ```text
> (http.host eq "adguard.selflabs.org" and starts_with(http.request.uri.path, "/dns-query")) or (http.host eq "monitor.selflabs.org" and starts_with(http.request.uri.path, "/api/sinal/"))
> ```
>
> Ao editar a regra por causa do AdGuard, mantenha a segunda metade. O contador é por
> endereço e vale para as duas metades juntas, então o limite de 400 também vale para os
> sinais do monitor.

---

## ✅ Parte 9: Validação Final

### No Servidor (Debian)

```bash
# 1. Testar DNS plain - deve retornar o IP de google.com
dig @IP_DA_ORANGEPI google.com

# 2. Testar DoH local - deve retornar "Bad Request" (confirma que o endpoint está ativo)
curl -s "http://localhost:8084/dns-query"

# 3. Testar DoH externo (após configurar o tunnel) - deve retornar "Bad Request"
curl -s "https://adguard.exemplo.com/dns-query"
```

> **Nota:** O `Bad Request` **é o resultado esperado** nos testes DoH (#2 e #3). O AdGuard rejeita a requisição por estar malformada (sem parâmetros DNS válidos), mas o fato de responder prova que o endpoint está ativo e acessível. O formato JSON (`application/dns-json`) não é suportado nesta configuração.

### No Painel do AdGuard

- **Dashboard:** Verificar se as queries aparecem no **Query Log**
- **Filtros:** Confirmar que as listas de bloqueio estão ativas (em **Filters**)
- **Clientes:** Após configurar o Deco S7, os IPs dos dispositivos devem aparecer na aba **Top Clients**

### Nos Dispositivos Externos

1. **iOS:** Instalar o perfil `.mobileconfig` e acessar um site com anúncios (ex: `uol.com.br`)
2. **Android:** Ativar o app DoH e acessar um site com anúncios
3. Verificar no **Query Log** do AdGuard que as queries aparecem e os domínios bloqueados estão marcados
4. Testar que o painel admin (`https://adguard.exemplo.com`) exige login, mas `https://adguard.exemplo.com/dns-query` responde sem autenticação

### ⚠️ Troubleshooting: Nada é bloqueado (proteção desligada)

O anúncio passa em todo aparelho e o **Query Log** não tem nenhuma linha bloqueada, mesmo com as listas atualizadas e ativas. Com a proteção desligada, nada vale: listas, regras personalizadas, controle parental e navegação segura.

```bash
docker exec adguardhome grep -n "protection_enabled" /opt/adguardhome/conf/AdGuardHome.yaml   # tem de ser true
docker exec adguardhome nslookup -type=a doubleclick.net 127.0.0.1                             # bloqueado: 0.0.0.0
```

**Fix:** religar a proteção no botão do topo do **Painel**. Em 06/11/2026 ela estava desligada sem prazo (`protection_disabled_until: null`) desde antes de 23/10, e o log não tinha nenhum bloqueio no período.

### 🔎 Ver as consultas de um aparelho só

Com **Anonimizar IP do cliente** ligado (`dns.anonymize_client_ip: true`), o Query Log grava a rede inteira como `192.168.0.0`, e filtrar pelo IP do aparelho não acha nada. Para ver um aparelho sem mudar o AdGuard, capture no namespace de rede do container, onde a consulta chega com o IP real (o DNAT do Docker preserva a origem):

```bash
docker run --rm --name dns-captura --net=container:adguardhome --cap-add=NET_RAW --cap-add=NET_ADMIN \
  alpine:3.20 sh -c "apk add --no-cache tcpdump >/dev/null && timeout 1800 tcpdump -i any -n -l -tttt 'host <IP_DO_APARELHO> and port 53'"
```

- O `timeout` encerra a captura em 30 minutos e o `--rm` apaga o container.
- Os horários saem em UTC, porque o Alpine não tem fuso.
- Para ler depois, monte uma pasta (`-v /tmp/captura:/cap`) e acrescente `-U -w /cap/dns.pcap --print`. No notebook, o `inspect_packet_capture` do [REA](./rea.md) lê o pcap.
- O que o aparelho mandar para o DNS secundário do Deco (`1.1.1.1`, Parte 6) não passa pelo AdGuard e não aparece aqui.

### 📺 Disney+ com anúncios na TV

Medido numa TV LG com webOS em 06/11/2026, no plano com anúncios. No play, o app pede o anúncio a `us-east-1.ads.digital.disneyadvertising.com` (CNAME `diproton-ads-prod-us-east-1.hulu.com.akadns.net`) e, quando ele aparece, avisa em `beacons.digital.disneyadvertising.com`. A **AdGuard DNS filter** já bloqueia `||disneyadvertising.com^`: com a proteção ligada, a TV recebe `0.0.0.0`, o vídeo toca sem anúncio e o aviso de exibição some. O app tenta de novo a cada 5 minutos e meio, sem efeito no vídeo.

Rastreadores que vêm junto com o anúncio e as listas padrão também bloqueiam: `video.adsafeprotected.com`, `events.tremorhub.com`, `googleads.g.doubleclick.net` e `pagead2.googlesyndication.com`. Playback e vídeo usam outros domínios (`*.bamgrid.com`, `*.media.dssott.com`), que continuam liberados.

### ⚠️ Troubleshooting: Filtros não funcionam no Desktop

Se celulares na mesma rede Wi-Fi estão sendo filtrados normalmente, mas o desktop ignora os bloqueios, a causa mais comum é **DNS fixo configurado manualmente no adaptador de rede**, sobrescrevendo o DHCP do roteador.

**Como verificar (Windows):**

```powershell
ipconfig /all
```

No adaptador Wi-Fi ativo, se aparecer:

```
DHCP Habilitado: Não
Servidores DNS: 8.8.8.8 / 1.1.1.1
```

O desktop está ignorando o AdGuard completamente.

**Correção:**

`Configurações > Rede e Internet > Wi-Fi > Propriedades de hardware > Editar atribuição de IP`

Mude de **Manual** para **Automático (DHCP)** e após salvar, execute:

```powershell
ipconfig /flushdns
```

O desktop passará a receber o IP do AdGuard Home via DHCP, igual aos demais dispositivos da rede.

### ⚠️ Troubleshooting: Aviso de permissão no diretório work

Log exibe na inicialização:

```
permcheck: warning: found unexpected permissions path=/opt/adguardhome/work perm=0755 want=0700
```

**Fix** - Rodar no Debian:

```bash
chmod 700 /srv/adguard/work
```

Reiniciar o container após o comando. O aviso desaparece nos logs seguintes.

### ⚠️ Troubleshooting: Nome `.ts.net` da Tailscale não abre com o perfil DoH

Com o perfil DoH instalado, o navegador do iPhone mostra `ERR_NAME_NOT_RESOLVED` para um endereço `<máquina>.<tailnet>.ts.net`, mesmo com a Tailscale conectada e "Use Tailscale DNS" ligado. Trocar o DNS do iPhone para automático faz abrir.

**Causa:** o perfil DoH manda todo o DNS do iPhone para o AdGuard e passa por cima do DNS da Tailscale. O AdGuard não conhece os nomes da tailnet.

**Correção:** no painel do AdGuard, **Filtros > Reescritas de DNS**, uma reescrita por endereço da máquina, com o nome completo:

- `<máquina>.<tailnet>.ts.net` → o IP `100.x.y.z` da máquina (`tailscale ip -4` nela);
- `<máquina>.<tailnet>.ts.net` → o IPv6 `fd7a:...` da máquina (`tailscale ip -6`), para a consulta AAAA também responder.

Esses IPs só funcionam dentro da tailnet: um aparelho fora dela recebe o endereço e não alcança nada. Confira com `nslookup <máquina>.<tailnet>.ts.net <IP do AdGuard>`.

### ⚠️ Troubleshooting: Upstream DNS falhando (Quad9)

Log exibe repetidamente:

```
dnsproxy: exchange failed upstream=https://dns10.quad9.net:443/dns-query
err="connection reset by peer" / "unexpected EOF"
```

O container não consegue alcançar o Quad9 via DoH. Isso causa resolução DNS instável com retries.

**Fix** - No painel AdGuard, **Configurações > Configurações de DNS > Servidores DNS primário**, substituir por:

```
https://cloudflare-dns.com/dns-query
https://dns.google/dns-query
```

Clicar em **Testar DNS primário** para validar e depois em **Aplicar**.

**O bootstrap também.** O bootstrap é o DNS comum que o AdGuard usa para achar o IP dos upstreams DoH (`cloudflare-dns.com`, `dns.google`). Até 06/12/2026 ele continuava no Quad9 (`9.9.9.10`, `149.112.112.10` e dois IPv6), que não responde por UDP nesta conexão, nem do host, e o IPv6 dá `network is unreachable` porque a rede do container não tem IPv6. O log enchia de `upstream_type=bootstrap ... i/o timeout` e `failed to init http client` (25 mil em dois dias). O cache otimista escondia a falha com respostas vencidas por até 12 h, e o que não estava no cache ficava sem resposta. Em **Configurações de DNS**, campo **DNS de bootstrap**, e no **DNS de fallback** (vazio até então):

```text
1.1.1.1
8.8.8.8
```

Só IPv4. Teste antes de aplicar: `docker exec adguardhome nslookup cloudflare-dns.com 1.1.1.1`.

### ⚠️ Troubleshooting: iPhone usa DoH dentro de casa (perfil não sai do caminho)

A regra do perfil (Parte 7.1) só tira o DoH quando **todos** os DNS do Wi-Fi estão na lista dela (`192.168.68.9` e `94.140.14.14`). Em 06/12/2026 o iPhone estava com DNS **manual** no Wi-Fi de casa (`94.140.14.14` e `94.140.15.15`): o `94.140.15.15` não está na lista, então o iPhone ficou no DoH em casa por semanas, sem DNS de reserva. Quando o AdGuard parou de responder em 30/11 (10 h sem nenhuma consulta), só o iPhone ficou sem internet; os outros aparelhos caíram no DNS 2 do Deco.

**Fix:** no iPhone, **Ajustes > Wi-Fi > ⓘ da rede de casa > Configurar DNS > Automático**. Confira na mesma tela que os servidores são os do Deco. No Query Log, o iPhone em casa aparece como `192.168.0.0` (plain) e não como `doh`.

---

## 🌐 Acessos

| Serviço                | Endereço                                |
| :--------------------- | :-------------------------------------- |
| Painel Admin (local)   | `http://IP_DA_ORANGEPI:8084`            |
| Painel Admin (externo) | `https://adguard.exemplo.com`           |
| DoH endpoint           | `https://adguard.exemplo.com/dns-query` |
