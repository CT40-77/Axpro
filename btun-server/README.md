# BTUN no Axpro — servidor independente

O Axpro atual continua sendo o servidor Rust e mantém seus protocolos, portas e units existentes. BTUN está incluído como um stack Go opcional separado porque implementa seu próprio protocolo, interface TUN, autenticação e roteamento IP; ele não deve ser conectado ao dispatcher Rust como um relay genérico.

A integração não ativa o BTUN durante a instalação ou atualização normal do Axpro. O deploy do BTUN usa `/usr/local/lib/btun`, `/etc/btun` e units `btun-*` próprias. Padrões: `7300/tcp+udp` para BTUN, `7080/tcp` para BHTTP e `7443/tcp` para XHTTP. Confira se estão livres antes de ativar, pois a configuração de rede de cada servidor pode variar.

## Compilar e instalar

Requisitos: Linux, Go 1.21+, `build-essential`, `libpam0g-dev` (headers PAM), systemd, `/dev/net/tun`, `iproute2` e `iptables`. Execute a partir da raiz do clone Axpro:

A opção 5 do menu Axpro detecta versões antigas do Go e, se necessário, baixa a versão estável oficial para `/opt/azpro-go`, confere o SHA-256 publicado nos metadados oficiais e usa essa cópia apenas para compilar o BTUN. O Go global do sistema não é substituído.

```sh
cd btun-server
./build-stack.sh
sudo ./deploy/btun/install.sh
```

A instalação apenas copia binários, configuração inicial e units; não as habilita nem modifica serviços Axpro. Revise `/etc/btun/server.env`, autenticação, portas, WAN e caminhos de certificado antes de ativar serviços. Instruções detalhadas estão em [`deploy/btun/README.md`](deploy/btun/README.md).

A configuração inicial usa PAM, nunca autenticação permissiva. Se escolher autenticação por arquivo, proteja `/etc/btun/users` com modo `0600` (as senhas ficam em texto puro). `BTUN_AUTH=allow` desliga autenticação e não é apropriado para servidores expostos.

Ativar `btun-routing` configura forwarding e regras NAT para a sub-rede do túnel. Faça isso apenas após revisar a interface WAN e a política de firewall da VPS. Para ativar sem XHTTP/certificado, omita `btun-xhttp`:

```sh
sudo systemctl enable --now btun-protocol btun-routing btun-bhttp
# Opcional, exige certificado válido nos caminhos configurados:
sudo systemctl enable --now btun-xhttp
```

Os testes automatizados do projeto usam dispositivo TUN falso onde necessário. Eles validam o protocolo e os relays, mas não provam conectividade real, firewall, encaminhamento/NAT ou compatibilidade com qualquer CDN/APK; isso requer teste ponta a ponta na VPS de destino.
