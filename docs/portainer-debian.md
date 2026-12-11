# Guia de Instalação: Docker + Portainer no Debian 13

Este guia mostra os passos para instalar o Docker Engine e Docker Compose. A interface de gerenciamento Portainer será instalada em um servidor Debian 13, centralizando os dados de configuração na pasta `/srv`.

**Nota de Arquitetura:** Este guia é universal e funciona tanto para arquiteturas **x86_64** (Intel/AMD) quanto **ARM** (como Raspberry Pi, Orange Pi, etc.), desde que estejam rodando Debian 13. Os scripts de instalação detectarão automaticamente a arquitetura correta.

## Parte 1: Instalação do Docker Engine

Siga estes passos no terminal do seu servidor Debian.

### 1. Atualizar Pacotes e Instalar Dependências

Vamos garantir que o sistema está atualizado e tem os certificados necessários.

```bash
sudo apt update
sudo apt install ca-certificates curl gnupg -y
```

### 2. Adicionar o Repositório Oficial do Docker

Adicionamos a chave GPG e o repositório oficial do Docker. O script detecta sua arquitetura automaticamente.

```bash
# Criar pasta para a chave
sudo install -m 0755 -d /etc/apt/keyrings

# Baixar a chave GPG
curl -fsSL https://download.docker.com/linux/debian/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg

# Adicionar o repositório à lista do apt
echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian \
  $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
```

### 3. Instalar o Docker Engine (Mais Recente)

Com o repositório configurado, atualizamos o `apt` e instalamos a versão mais recente do Docker e seus componentes.

```bash
# Atualiza a lista de pacotes após adicionar o repo
sudo apt update

# Instala os pacotes
sudo apt install \
  docker-ce \
  docker-ce-cli \
  containerd.io \
  docker-buildx-plugin \
  docker-compose-plugin

# Verifica se o Docker instalou corretamente
sudo docker version
```

> **Nota sobre histórico de bugs:** No passado (ex: com Docker 29.x e Portainer 2.33.3), problemas de incompatibilidade exigiam fixar o Docker em uma versão específica (como a 5.28). Atualmente, a versão mais recente ("latest") funciona sem problemas. Se no futuro um bug similar ocorrer e você precisar fazer o downgrade/travar uma versão, consulte o **Anexo B: Instalar e Travar uma Versão Específica do Docker** no final deste guia.

### 4. (Importante!) Adicionar seu Usuário ao Grupo Docker

Isso permite que você execute comandos do Docker sem precisar usar `sudo` toda vez.

```bash
sudo usermod -aG docker $USER
```

**⚠️ Atenção:** Após rodar este comando, você precisa **reiniciar o servidor** ou **sair e entrar novamente** (fazer logoff/login) para que a mudança tenha efeito.

## Parte 2: Instalação do Portainer

Agora que o Docker está funcionando, vamos instalar o Portainer para gerenciá-lo.

### 1. Criar a Pasta de Dados do Portainer

Seguindo nosso padrão, vamos criar a pasta de configuração dentro de `/srv`.

```bash
sudo mkdir -p /srv/portainer
```

### 2. Iniciar o Container do Portainer

Este comando irá baixar e executar o Portainer. A imagem `portainer/portainer-ce:latest` é multi-arquitetura e funcionará automaticamente.

**Portas mapeadas:**

- `9000:9000` → Interface web via **HTTP**
- `9443:9443` → Interface web via **HTTPS** (certificado autoassinado)

```bash
sudo docker run -d \
  -p 9000:9000 \
  -p 9443:9443 \
  --name portainer \
  --restart=always \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v /srv/portainer:/data \
  portainer/portainer-ce:latest
```

## Parte 3: Acesso ao Portainer

Após alguns segundos, o Portainer estará no ar e pronto para ser configurado.

### 1. Pegar o setup token nos logs

Desde o Portainer 2.43 (e 2.39.4 no ramo LTS), uma instalação nova exige um **setup token** para criar o primeiro administrador. Ele impede que outra pessoa na rede chegue antes de você na tela de cadastro e assuma a instância. O token é gerado a cada inicialização do container e aparece apenas nos logs:

```bash
sudo docker logs portainer 2>&1 | grep setup_token= | tail -1
```

A saída é `setup_token=` seguido de 64 caracteres hexadecimais. Copie só o que vem depois do `=`.

> ⚠️ **Janela de 5 minutos.** Se o administrador não for criado em até 5 minutos depois que o container sobe, o Portainer trava o setup por segurança. Reinicie com `sudo docker restart portainer` e rode o comando acima de novo: cada reinício gera um token novo e invalida o anterior. O `tail -1` garante que você pegue sempre o mais recente.

> ℹ️ Para definir o token você mesmo em vez de buscar no log, acrescente `--setup-token SEU_TOKEN_AQUI` **depois** do nome da imagem no `docker run`. Existe também `--no-setup-token`, que desliga a proteção: só faz sentido em rede totalmente isolada.

### 2. Criar o administrador

1.  Abra seu navegador de internet.
2.  Acesse o endereço: `http://IP_DO_SEU_DEBIAN:9000`
    - (Substitua `IP_DO_SEU_DEBIAN` pelo IP do seu servidor).
    - Se preferir acessar via HTTPS, use `https://IP_DO_SEU_DEBIAN:9443`. Nesse caso, o navegador exibirá um aviso de certificado autoassinado, clique em "Avançado" e "Aceitar o risco".
3.  Preencha **Username** e **Password** (mínimo de 12 caracteres), cole o token no campo **Setup token** e clique em **Create user**.
4.  Na tela **Set up Edge Compute**, deixe **Enable Edge Compute features** desligado e clique em **Skip**. O Edge Compute serve para um Portainer central gerenciar servidores que ele não alcança (atrás de NAT, com agente e túnel reverso); aqui o Portainer gerencia o Docker da própria máquina. Dá para ligar depois em **Settings**, se um dia for preciso. Telas vistas no Portainer CE 2.45.5 LTS em 11/12/2026.
5.  Na tela **Environment Wizard** (**Quick Setup**), clique em **Get Started**: é o Docker local, em que o próprio Portainer roda, e ele já aparece conectado. O **Add Environments** é para ligar outros servidores e não entra aqui.

Pronto! Seu ambiente Docker e Portainer está 100% operacional. 🚀

## Anexo A: Removendo Fixação de Versão Antiga

Se você seguiu versões anteriores deste guia e havia "travado" a versão do Docker na 5.28 (devido a um antigo bug de compatibilidade com o Portainer), siga os passos abaixo para destravar e atualizar para a versão mais recente:

```bash
# Destrava os pacotes do Docker
sudo apt-mark unhold docker-ce docker-ce-cli

# Atualiza para a versão mais recente
sudo apt update
sudo apt upgrade docker-ce docker-ce-cli
```

## Anexo B: Instalar e Travar uma Versão Específica do Docker (Troubleshooting)

Caso futuros bugs de compatibilidade exijam o uso de uma versão específica do Docker (como ocorria no passado com a versão 5.28), este é o procedimento histórico documentado para consulta:

### 1. Instalar Versão Específica

Atualizamos o `apt` e instalamos a versão exata do Docker:

```bash
# Atualiza a lista de pacotes
sudo apt update

# Define a string da versão exata (Exemplo baseado no Trixie/Debian 13)
VERSION_STRING=5:28.5.2-1~debian.13~trixie

# Instala os pacotes com a versão "pinada"
sudo apt install \
  docker-ce=$VERSION_STRING \
  docker-ce-cli=$VERSION_STRING \
  containerd.io \
  docker-buildx-plugin \
  docker-compose-plugin
```

### 2. Travar a Versão do Docker

Para evitar que um `sudo apt upgrade` acidental atualize o Docker e quebre a compatibilidade, nós "travamos" (hold) os pacotes na versão instalada.

```bash
sudo apt-mark hold docker-ce docker-ce-cli
```
