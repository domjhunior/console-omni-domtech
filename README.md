# Console Omni DomTech

Ferramenta aberta de diagnóstico, reparo, manutenção e pós-formatação para Windows 10/11 x64, criada para uso em bancada técnica.

> O executável solicita privilégios de administrador. Leia cada confirmação antes de executar ações de reparo, limpeza, rede ou instalação.

## Funcionalidades

- Laudo técnico com serial mascarado por padrão e sem chave OEM.
- Dispositivos com erro, saúde de discos e bateria.
- Diagnóstico de rede, DNS, gateway e conectividade.
- Reparo DISM CheckHealth, ScanHealth, RestoreHealth e SFC com resultado interpretado.
- Otimização de SSD/HDD conforme o tipo de mídia.
- Ponto de restauração e plano de energia Desempenho Máximo com restauração.
- Runtimes e aplicativos essenciais pelo Winget.
- Atualização de aplicativos e do Windows Update.
- Limpeza segura de temporários antigos, sem apagar Prefetch.
- Análise e limpeza do WinSxS com confirmações reforçadas.
- Flush DNS/ARP/NetBIOS e reset completo de rede protegido por confirmação digitada.
- Ajustes de interface com backup e opção de desfazer.
- Chave OEM mascarada por padrão e nunca gravada em laudo ou log.
- Logs por sessão e resultados interpretados, sem despejar saída bruta sem necessidade.

## Transparência

O executável contém o script PowerShell público deste repositório e o grava em `C:\ProgramData\DomTech\ConsoleOmni\scripts`. Para ver o caminho do script extraído sem abrir o menu:

```powershell
.\Console_Omni_DomTech.exe --extrair-script
```

Para mostrar somente o diagnóstico rápido:

```powershell
.\Console_Omni_DomTech.exe --diagnostico
```

## Compilação

O build oficial é automatizado pelo GitHub Actions em `.github/workflows/build.yml`, usando o código-fonte e os scripts deste repositório. O artefato gerado é `Console_Omni_DomTech.exe` para Windows x64.

## Privacidade

Este programa não transfere informações para outros sistemas de rede, exceto quando o usuário solicita uma operação que depende de rede, como Winget, Windows Update, diagnóstico de conectividade ou download de aplicativos. Logs e laudos são gravados localmente.

## Code signing policy

Free code signing provided by [SignPath.io](https://about.signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).

- Committers and reviewers: [domjhjunior](https://github.com/domjhjunior)
- Approvers: [domjhjunior](https://github.com/domjhjunior)
- Privacy policy: este programa não transfere informações para outros sistemas de rede, exceto operações de rede solicitadas pelo usuário, conforme a seção Privacidade acima.

## Licença

Distribuído sob a GNU General Public License v3.0. Consulte o arquivo `LICENSE`.

O nome DomTech e o logotipo identificam o projeto original; a licença do código não concede direito de apresentar versões modificadas como se fossem lançamentos oficiais da DomTech.
