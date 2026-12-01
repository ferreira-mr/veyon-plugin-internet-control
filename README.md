# Plugin Veyon - InternetControl (Controle de Internet para Salas de Aula)

[![Veyon Version](https://img.shields.io/badge/Veyon-4.10%2B-blue.svg)](https://veyon.io)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011%20(64--bit)-brightgreen.svg)](#)
[![License](https://img.shields.io/badge/License-GPLv2-green.svg)](#)

O **InternetControl** é um plugin de alto desempenho para o **Veyon (versão 4.10+)**, desenvolvido sob medida para **laboratórios de informática e salas de aula com ambiente Windows**. 

Ele inicia os computadores dos alunos em **Somente sites permitidos**, com serviços escolares prontos para uso. Pela barra do **Veyon Master**, o professor pode manter esse padrão, **Liberar Tudo** temporariamente ou **Bloquear Tudo**.

---

## 🎯 Por que este plugin foi criado?

Em salas de aula e laboratórios de informática, os computadores são ferramentas pedagógicas extraordinárias, mas também representam a **maior fonte de distração para os estudantes**. Durante uma explicação ou atividade prática, redes sociais, jogos online, vídeos e abas de conversas competem constantemente pela atenção dos alunos, prejudicando o ritmo pedagógico e o aprendizado coletivo.

Por padrão, o **Veyon não possui nativamente um recurso para bloquear ou filtrar o acesso à internet**. Os professores dispunham apenas do bloqueio total de tela (que trava teclado e mouse, impedindo os alunos de usarem softwares locais como editores de texto, IDEs de programação ou ferramentas gráficas) ou precisavam contar com a disciplina individual de cada estudante em meio a um oceano de distrações digitais.

O **InternetControl** foi desenvolvido para preencher exatamente essa lacuna:
- **Devolver o foco pedagógico à aula:** Permite que o professor conduza momentos de explicação teórica ou exercícios práticos mantendo os computadores utilizáveis para os programas da aula, porém sem qualquer distração externa da web.
- **Ambiente seguro para avaliações e pesquisas dirigidas:** Possibilita a realização de provas online e atividades de pesquisa focada liberando exclusivamente os portais necessários (como Moodle, formulários da instituição ou artigos de referência) e barrando automaticamente todo o restante.
- **Padrão escolar pronto:** Gemini, Google Classroom, Drive, Docs, Planilhas, Apresentações, Canva e Transit Room começam liberados. O professor pode ajustar cada serviço e acrescentar endereços próprios.
- **Três comandos de internet:** O professor escolhe diretamente entre somente sites permitidos, liberação total temporária ou bloqueio total. A escolha pode ser aplicada aos alunos selecionados.
- **Simplicidade e autonomia para o docente:** Sem depender de equipes de infraestrutura, roteadores de rede complexos ou configurações manuais demoradas, o professor ganha o poder de gerenciar a conectividade de toda a sala com um único clique.
- **Rigor técnico sem atritos:** Funciona de forma automática e transparente em todos os navegadores modernos, impedindo tentativas comuns de burlar o filtro (como abas anônimas ou navegadores secundários) e sem que os alunos percam seus trabalhos ou abas já abertas.

---

## 🚀 Recursos Principais

| Recurso | Descrição |
| :--- | :--- |
| 🛡️ **Somente sites permitidos** | Inicia e mantém os computadores na lista escolar, bloqueando os demais endereços. |
| 🌐 **Liberar Tudo** | Libera temporariamente todos os sites na sessão atual do aluno. No próximo logon, volta para Somente sites permitidos. |
| 🚫 **Bloquear Tudo** | Bloqueia o acesso externo sem apagar a lista escolar salva. |
| ⚙️ **Configurar Sites** | Permite marcar os serviços escolares e cadastrar endereços adicionais. A lista é sincronizada com os alunos quando conectam ao Master. |
| 🌐 **Compatibilidade Universal** | Suporte total e rigoroso aos principais navegadores: **Microsoft Edge, Google Chrome, Mozilla Firefox, Brave, Opera e Opera GX**. |
| ⚡ **Atualização Instantânea** | Os navegadores abertos no aluno são atualizados na hora. O professor não precisa pedir para nenhum aluno fechar navegador. |
| 🔄 **Restauração de Abas** | Ao reiniciar o navegador para aplicar o bloqueio ou liberação, as abas do aluno são preservadas (`--restore-last-session`). Nenhum trabalho escolar é perdido. |
| 🔒 **Anti-Burla Rigoroso** | Desativa navegação anônima (*InPrivate*), neutraliza o *Startup Boost* do Edge, desativa protocolos de bypass (QUIC/HTTP3) e bloqueia perfis pessoais não autorizados. |
| 🏫 **Preservação da Rede Local** | A comunicação entre o computador do professor e os alunos (portas 11100 e 11400), o compartilhamento de arquivos na rede da escola e impressoras locais **nunca são afetados**. |
| ⚡ **Desbloqueio Imediato** | Ao clicar em Liberar, a internet é restaurada no aluno em menos de 10 milissegundos. |

---

## 👨‍🏫 Guia de Uso para Professores (Docentes)

Na barra superior do **Veyon Master**, você verá quatro comandos dedicados ao controle de internet:

```
[ 🛡️ Somente sites permitidos ]   [ 🌐 Liberar Tudo ]   [ 🚫 Bloquear Tudo ]   [ ⚙️ Configurar Sites ]
```

### 1. Somente sites permitidos
Este é o padrão aplicado ao entrar em uma nova sessão do Windows no aluno. Permite as ferramentas escolares marcadas e bloqueia os demais sites.

- Selecione os alunos desejados e clique em **Somente sites permitidos**. Sem seleção, o comando usa os computadores exibidos pela filtragem atual do Veyon.
- **Para voltar ao padrão após uma liberação total:** Clique em **Somente sites permitidos**. O aluno usa os serviços e endereços salvos na configuração.

---

### 2. Liberar Tudo
Use quando os alunos precisarem navegar livremente durante a aula.

- Selecione os alunos desejados e clique em **Liberar Tudo**. O firewall e as políticas do plugin são removidos para eles.
- A liberação dura até o próximo logon do Windows. Fechar o Master ou perder a conexão não muda o modo da sessão atual.

### 3. Bloquear Tudo
Use para impedir o acesso externo à internet.

- Selecione os alunos desejados e clique em **Bloquear Tudo**. O plugin bloqueia por firewall e pelas políticas dos navegadores.
- A lista escolar continua salva. Clique em **Somente sites permitidos** para voltar a ela.

---

### 4. Como Cadastrar e Editar Sites Liberados
Clique no botão **⚙️ Configurar Sites**:

1. Marque os serviços que a turma poderá usar. Os serviços vêm marcados por padrão. Acrescente sites próprios, um por linha, se necessário:
   ```text
   https://portal.minhaescola.edu.br/atividade/*
   moodle.minhaescola.edu.br
   ```
2. Use **Restaurar padrão escolar** para marcar novamente todos os serviços incluídos por padrão.
3. Clique em **OK**. Alunos já conectados recebem a alteração e os que conectarem depois recebem a lista atualizada.
4. A lista fica salva no computador do professor e no aluno e não é apagada ao usar **Liberar Tudo** ou **Bloquear Tudo**.

> [!TIP]
> **Alteração em Tempo Real:** Ao salvar, os alunos conectados recebem a nova lista. O modo **Somente sites permitidos** reaplica a política imediatamente. Em **Liberar Tudo** e **Bloquear Tudo**, a lista fica atualizada para a próxima vez que o professor selecionar o padrão.

---

## 📝 Recomendações para Cadastrar URLs

Para garantir que o filtro funcione com perfeição, siga estas recomendações simples:

- **Domínio sem caminho:** `wikipedia.org` libera HTTP ou HTTPS no domínio e seus subdomínios.
- **Endereço com caminho:** Use uma URL completa, por exemplo `https://portal.minhaescola.edu.br/atividade/*`, para limitar a liberação àquele caminho. O caminho diferencia maiúsculas e minúsculas.
- A lista padrão dá acesso às ferramentas Google sem liberar a página de Pesquisa Google ou a navegação direta no YouTube. Acrescente esses serviços como sites adicionais se a atividade precisar deles.
- **Sites com serviços associados (Google Forms / Moodle / Autenticação):**
  - Se você aplicar uma prova via **Google Forms**, além de `docs.google.com`, adicione também `accounts.google.com` (para login) e `gstatic.com` (para carregar imagens e estilos do formulário).
  - Se o Moodle da escola usar login institucional integrado (ex: `login.escola.edu.br`), lembre-se de listar tanto o Moodle quanto o domínio de autenticação.

---

## 💻 Instalação Passo a Passo

### Pré-requisitos
- Sistema Operacional: **Windows 10 ou Windows 11 (64 bits)** em todas as máquinas.
- **Veyon 4.10.x** já instalado tanto no computador do professor quanto nos computadores dos alunos.

---

### A. No Computador do Professor (Veyon Master)

1. Baixe ou copie a pasta deste projeto no computador do professor.
2. Localize o arquivo **`instalar_plugin.bat`**.
3. Clique com o botão direito sobre ele e selecione **"Executar como Administrador"**.
4. O instalador executará os seguintes passos automaticamente:
   - Encerra temporariamente o serviço do Veyon.
   - Instala a biblioteca `internetcontrol.dll` em `C:\Program Files\Veyon\plugins\`.
   - Oculta a tela do computador do próprio professor da grade de monitoramento (para evitar efeito de espelho infinito).
   - Reinicia o serviço do Veyon.
5. Abra o **Veyon Master**. Os comandos de internet estarão disponíveis na barra de ferramentas.

---

### B. Nos Computadores dos Alunos (Veyon Server)

Nos computadores dos alunos só é necessário instalar o arquivo uma única vez:

1. Copie os arquivos **`instalar_aluno.bat`**, **`internetcontrol.dll`** e **`perfil_sala_aluno.ps1`** para o computador do aluno (ou acesse via compartilhamento de rede / pendrive).
2. Clique com o botão direito em **`instalar_aluno.bat`** e selecione **"Executar como Administrador"**. O script identifica a máquina como aluno para habilitar o modo padrão.
3. O instalador bloqueia a instalação de extensões e marca as extensões existentes para remoção no Google Chrome e Microsoft Edge. As políticas são atualizadas quando os navegadores aplicarem/recarregarem suas políticas.
4. O script instalará o plugin, registrará os módulos e reiniciará o serviço do aluno em segundos.
5. Pronto! O computador do aluno já responderá imediatamente a todos os comandos do professor.

Para bloquear o Wi-Fi, liberar a execução de aplicativos ou reverter os ajustes, copie **`menu_wifi_admin.bat`**, **`bloqueia-wifi.ps1`**, **`liberar_apps_bloquear_instalacao.ps1`**, **`restaurar_windows_aluno.ps1`**, **`perfil_sala_aluno.ps1`** e **`otimizar_desempenho_aluno.ps1`** para a mesma pasta no aluno. Execute `menu_wifi_admin.bat`; ele solicita elevação de Administrador e oferece as opções. A restauração pede que você digite `RESTAURAR`, usa os backups em `C:\ProgramData\VeyonInternetControl`, retira a DLL do carregamento do Veyon e mantém cópias em uma pasta `rollback_...`. Confira o resultado em `C:\ProgramData\VeyonInternetControl\restauracao_windows.log`.

O plugin antigo salvava somente um marcador indicando que ativou o Firewall, sem registrar o estado original separado de cada perfil. Por segurança, a restauração mantém o Firewall ligado por padrão. O parâmetro `-RestoreFirewallToOff` desliga os três perfis e só deve ser usado se esse era o estado anterior conhecido.

O script `liberar_apps_bloquear_instalacao.ps1` salva o AppLocker e as políticas de instalação antes de alterar. Ele libera as coleções locais do AppLocker e bloqueia MSI não gerenciado, instalação de pacotes Windows por não administradores e acesso à Microsoft Store. A política MSI ainda permite instalações gerenciadas; políticas de Store/MSIX dependem da edição do Windows. Bloquear o acesso à Store também impede obter por ela atualizações de aplicativos enquanto a política estiver ativa. Instaladores EXE que fazem instalação por usuário, além de políticas de domínio ou MDM, podem não ser bloqueados por estas políticas locais. Para restaurar apenas esses ajustes, execute o script com `-Mode Restore`; o restaurador geral também o chama quando encontra o backup.

Para conectar ao perfil já salvo `WIFI_CE368_SENAI` e bloquear as páginas e os atalhos de Wi-Fi das contas locais padrão existentes, execute **`bloqueia-wifi.ps1`** como Administrador. O script não apaga perfis Wi-Fi e salva um backup próprio; para desfazer, use `bloqueia-wifi.ps1 -Mode Restore`. A política da tela de entrada esconde o seletor de rede para todas as contas. Depois do login, os administradores mantêm acesso às próprias configurações; as contas locais padrão não veem os controles de Wi-Fi. Reexecute o script após criar outra conta local padrão. No Windows 11 22H2 ou posterior, o painel inteiro de Configurações Rápidas é removido para essas contas, incluindo os controles de volume e brilho. Faça logoff e reinicie para aplicar as políticas.

> [!NOTE]
> **Dica para Administradores de TI:** Se distribuir a DLL diretamente por GPO ou PDQ Deploy, grave também `HKLM\SOFTWARE\VeyonInternetControl\MachineRole` como `Student` em cada aluno e `Master` no computador do professor.

---

## 🆘 Solução de Dúvidas e Emergências

### ❓ E se faltar energia ou o professor esquecer a internet dos alunos bloqueada?
O plugin possui mecanismos de proteção contra bloqueios travados:
- **Ao reiniciar ou iniciar uma nova sessão:** O aluno volta ao modo **Somente sites permitidos**. As escolhas temporárias de liberar tudo ou bloquear tudo duram apenas naquela sessão do Windows.
- **Script de Liberação de Emergência:** Execute **`liberar_internet_emergencia.bat`** como Administrador no aluno. Ele libera a sessão atual e, no próximo logon, o plugin volta ao padrão escolar.

### ❓ O Veyon vai travar ou parar de exibir a tela do aluno quando eu bloquear a internet?
**Não.** O plugin foi projetado com prioridade para manter o Veyon 100% ativo. O bloqueio só atua sobre conexões de saída públicas (portas 80 e 443 para a internet). As redes locais privadas (faixas `192.168.x.x`, `10.x.x.x`, `172.16.x.x`) e as portas do Veyon (11100 e 11400) permanecem totalmente abertas.

### ❓ Se o aluno tiver uma conta pessoal conectada no Microsoft Edge, ele consegue navegar?
**Não.** Versões recentes do Edge (116+) ignoravam regras de bloqueio se houvesse conta pessoal conectada. Nosso plugin detecta automaticamente perfis pessoais no Edge e aplica travas administrativas em tempo de execução para garantir que o bloqueio seja rigorosamente cumprido.

### ❓ Onde ficam os registros (logs) para conferência de TI?
Todos os eventos de bloqueio, liberação e reinicialização de navegadores são gravados no arquivo:
`C:\ProgramData\VeyonInternetControl\internetcontrol.log`

---

## 🛠️ Para Desenvolvedores e Equipe de TI (Compilação)

Caso deseje compilar o plugin a partir do código-fonte:

### Requisitos
- Windows 10/11 (64-bit)
- **MSYS2** (`C:\msys64`) com o ambiente **MINGW64**:
  - `mingw-w64-x86_64-gcc`
  - `mingw-w64-x86_64-qt6-base`
  - `mingw-w64-x86_64-cmake`
  - `mingw-w64-x86_64-ninja`

### Compilando
Abra o PowerShell na pasta do projeto e execute:
```powershell
.\build.ps1
```

A DLL compilada será gerada em `build\internetcontrol.dll`. Para compilar e instalar diretamente na máquina local:
```powershell
.\build.ps1 -Deploy
```

---

## 📄 Licença

Este plugin é distribuído sob a licença GNU General Public License v2 (GPLv2), compatível com a licença do projeto oficial Veyon.
