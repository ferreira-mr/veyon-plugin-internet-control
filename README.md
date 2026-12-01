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
| 🌐 **Navegadores da sala** | Mantém **Microsoft Edge e Google Chrome**, remove navegadores adicionais registrados e aplica políticas obrigatórias aos dois navegadores permitidos. |
| ⚡ **Atualização Instantânea** | Os navegadores abertos no aluno são atualizados na hora. O professor não precisa pedir para nenhum aluno fechar navegador. |
| 🔄 **Restauração de Abas** | Ao reiniciar o navegador para aplicar o bloqueio ou liberação, as abas do aluno são preservadas (`--restore-last-session`). Nenhum trabalho escolar é perdido. |
| 🔒 **Anti-Burla Rigoroso** | Desativa navegação anônima (*InPrivate*), neutraliza o *Startup Boost* do Edge, desativa protocolos de bypass (QUIC/HTTP3) e bloqueia perfis pessoais não autorizados. |
| 🏫 **Preservação da Rede Local** | A comunicação entre o computador do professor e os alunos (portas 11100 e 11400), o compartilhamento de arquivos na rede da escola e impressoras locais **nunca são afetados**. |
| ⚡ **Desbloqueio Imediato** | Ao clicar em Liberar, a internet é restaurada no aluno em menos de 10 milissegundos. |
| 🔇 **Controle de áudio** | O aluno inicia cada sessão silenciado. O professor pode usar **Silenciar som** e **Liberar som** no Veyon Master. |
| 🏫 **Perfil de sala** | O instalador oculta widgets, fixa a personalização do Windows, desativa o Bluetooth e restringe a execução de programas fora das pastas aprovadas pela TI. |

---

## 👨‍🏫 Guia de Uso para Professores (Docentes)

Na barra superior do **Veyon Master**, você verá quatro comandos de internet e dois de áudio:

```
[ 🛡️ Somente sites permitidos ]   [ 🌐 Liberar Tudo ]   [ 🚫 Bloquear Tudo ]   [ 🔇 Silenciar som ]   [ 🔊 Liberar som ]   [ ⚙️ Configurar Sites ]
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

Para usar **Silenciar som** e **Liberar som**, compile a versão 1.3 ou posterior e instale a nova DLL no Veyon Master e nos computadores dos alunos.

---

### B. Nos Computadores dos Alunos (Veyon Server)

Nos computadores dos alunos só é necessário instalar o arquivo uma única vez:

1. Copie **`instalar_aluno.bat`**, **`perfil_sala_aluno.ps1`**, **`otimizar_desempenho_aluno.ps1`**, o **`internetcontrol.dll`** e a imagem `papel-de-parede` (JPEG ou PNG, com ou sem extensão) para o computador do aluno (ou acesse via compartilhamento de rede / pendrive).
2. Clique com o botão direito em **`instalar_aluno.bat`** e selecione **"Executar como Administrador"**. O script identifica a máquina como aluno para habilitar o modo padrão.
3. O script instalará o plugin, registrará os módulos e reiniciará o serviço do aluno em segundos.
4. Pronto! O computador do aluno já responderá imediatamente a todos os comandos do professor.

O script copia a imagem para `C:\ProgramData\VeyonClassroom`, para que ela continue disponível após remover a mídia de instalação. Sem uma imagem válida, as demais configurações são aplicadas, mas a área de trabalho e a tela de bloqueio não recebem a imagem padronizada. Confira o aviso no log.

O perfil do aluno aplica políticas gerenciadas para extensões, temas e personalização do Chrome e Edge, define `https://sp.senai.br/` como página inicial e endereço de abertura, desativa os widgets, bloqueia alterações no menu Iniciar, na barra de tarefas e nas páginas de personalização do Windows, aplica o plano de fundo fixo e desativa o Bluetooth e os dispositivos Bluetooth detectados. As extensões existentes são removidas ao reabrir Chrome ou Edge e novas instalações ficam bloqueadas. Os aplicativos já instalados em `Program Files`, incluindo outros navegadores, permanecem acessíveis aos alunos. No Windows 11 22H2 ou posterior, oculta as Configurações Rápidas, incluindo os controles de brilho, Wi-Fi e volume. Restringe o Wi-Fi à rede `WIFI_CE368_SENAI`, remove os outros perfis salvos, impede os controles de conexão da conta do aluno e usa uma tarefa protegida do sistema para reativar a placa e o rádio Wi-Fi por software e reconectar a cada 3 segundos. O brilho é definido em 100% nos monitores compatíveis com WMI ou DDC/CI e reaplicado por tarefas protegidas a cada 3 segundos. O esquema do ponteiro é restaurado ao padrão do Windows nos perfis de usuário e a política impede mudanças. A senha local não expira para contas locais ativas.

O instalador preserva os aplicativos já instalados. A política salva a configuração local anterior e permite aos alunos executar os binários do Windows, os programas instalados em `Program Files` e os aplicativos empacotados assinados que já estejam instalados. Executáveis e scripts em pastas do perfil do aluno continuam bloqueados. Contas padrão não podem instalar pacotes MSI; a instalação de Appx é bloqueada nas edições do Windows compatíveis, e a Microsoft Store fica oculta. A conta administrativa e o sistema continuam podendo fazer manutenção. Para manter esse limite, as contas dos alunos devem ser padrão, sem privilégios administrativos.

O brilho depende do suporte do monitor e do driver ao controle WMI ou DDC/CI. Em monitores externos, DDC/CI precisa estar habilitado no menu físico do monitor; alguns equipamentos não expõem nenhum desses controles. Um botão físico ou chave de rádio de hardware pode interromper temporariamente a conexão ou alterar o brilho até que o sistema consiga reaplicar as políticas. A política de ponteiros usa o esquema padrão presente no perfil padrão do Windows. O Wi-Fi não pode ser mantido conectado se o rádio físico estiver desligado, o ponto de acesso estiver indisponível ou a senha da rede não estiver configurada.

O instalador aplica o perfil completo automaticamente e chama também `otimizar_desempenho_aluno.ps1`. Esse segundo script desativa convites de conta pessoal e a inicialização automática do OneDrive antes do primeiro acesso, além de conteúdo promocional do Windows, preservando a sincronização escolar de contas já configuradas. Para conferir os valores, execute como administrador `otimizar_desempenho_aluno.ps1 -Status`; para restaurar o backup criado por ele, use `otimizar_desempenho_aluno.ps1 -Restore`. A restauração do perfil principal não restaura esses valores de desempenho.

Para operar apenas o Wi-Fi depois da instalação, execute o PowerShell como administrador na pasta do script com `-WifiMode Release` para liberar os filtros da sala e remover a tarefa de reconexão, `-WifiMode Forget` para apagar perfis salvos exceto a rede oficial ou `-WifiMode Status` para consultar redes, filtros, conexão atual, tarefas de reconexão/brilho e expiração de senha. Para remover também as políticas que impedem a alteração da conexão, use `-Restore`, que restaura todo o perfil da sala e remove as tarefas de brilho. Para outra rede, informe também `-Ssid "NOME_DA_REDE"`. A liberação remove os filtros WLAN configurados pelo perfil da sala.

Favoritos, senhas e histórico já salvos são preservados; os alunos não podem editar favoritos. As extensões que já existem serão removidas quando o Chrome ou Edge for reaberto, e novas instalações ficam bloqueadas.

Como o AppLocker permite executar os programas instalados em `Program Files`, faça primeiro a auditoria em uma estação piloto e confira se os aplicativos usados nas aulas continuam disponíveis. Políticas de domínio podem afetar a política efetiva da máquina. O script aplica os perfis locais atuais e o perfil padrão para novas contas; perfis de usuários já apagados não estão mais disponíveis para alteração.

O script também bloqueia a instalação de aplicativos web iniciada pelos navegadores. Em estações locais sem domínio ou gerenciamento de dispositivos, o Edge pode ignorar a política de inicialização; os atalhos públicos abrem o portal SENAI. Para forçar também a página aberta na inicialização do Edge, a Microsoft exige que o Windows seja associado ao Active Directory/Microsoft Entra ou inscrito no gerenciamento de dispositivos.

O bloqueio AppLocker é aplicado ao executar o instalador. Para observar tentativas de execução antes do bloqueio, execute `perfil_sala_aluno.ps1 -AuditOnly` como administrador em uma estação piloto. Esse modo ainda aplica as demais políticas e remove navegadores adicionais.

Para restaurar os valores de registro, políticas, serviços, dispositivos Bluetooth, arquivo de fundo, brilho, regras locais do AppLocker e política de senha capturados na primeira aplicação, execute `perfil_sala_aluno.ps1 -Restore` como administrador. A restauração também remove os filtros WLAN e a tarefa de manutenção da sala. Reinicie a estação após aplicar ou restaurar; feche e reabra o Chrome e o Edge para recarregar as políticas. O log de aplicação e pendências fica em `C:\ProgramData\VeyonInternetControl\perfil_sala.log`.

> [!NOTE]
> **Dica para Administradores de TI:** Se distribuir a DLL diretamente por GPO ou PDQ Deploy, grave também `HKLM\SOFTWARE\VeyonInternetControl\MachineRole` como `Student` em cada aluno e `Master` no computador do professor.

---

## 🆘 Solução de Dúvidas e Emergências

### ❓ E se faltar energia ou o professor esquecer a internet dos alunos bloqueada?
O plugin possui mecanismos de proteção contra bloqueios travados:
- **Ao reiniciar ou iniciar uma nova sessão:** O aluno volta ao modo **Somente sites permitidos**. As escolhas temporárias de liberar tudo ou bloquear tudo duram apenas naquela sessão do Windows.
- **Script de Liberação de Emergência:** Execute **`liberar_internet_emergencia.bat`** como Administrador no aluno. Ele libera a sessão atual e, no próximo logon, o plugin volta ao padrão escolar.
- A liberação emergencial remove os filtros de internet do Veyon e mantém as políticas permanentes de navegadores e personalização da sala.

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
