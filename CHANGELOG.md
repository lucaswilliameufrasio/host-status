# Changelog

All notable changes to this project will be documented in this file.

## [0.1.0] - 2026-12-08

### Bug Fixes

- *(linux)* Ler o journal do sshd em lotes e só com a mensagem
- *(insights)* Aparelhos com MAC aleatório e período de aprendizado; fail2ban só pesa contra tentativas da internet

### Features

- Host-status, painel leve de métricas, acessos SSH e proteções para macOS e Linux
- *(install)* Liberar a porta da Tailscale também no firewalld
- *(store)* Agregar quem entrou por SSH, tentativas e histórico de portas
- *(insights)* Tirar conclusões de SSH, serviços, memória, portas e aparelhos
- *(collector)* Leituras e quem entrou no documento, com serviços em falha, OOM e nomes das chaves
- *(www)* Card Leitura e tabela Quem entrou; checagem de serviço sem conectar em porta que já está ouvindo
- *(build)* Exibir versão e commit no painel
- *(deploy)* Adicionar assistente SSH para Linux

### Performance

- *(store)* Índice por tipo de evento para as consultas da leitura

