# Changelog

## 7.1.6 — 26/12/2026

- Corrige a opção 12 do Winget, que chamava uma função inexistente por fusão incorreta entre a consulta e a atualização.

## 7.1.5 — 26/12/2026

- SFC lê a saída em Unicode e mostra o resultado interpretado da verificação de integridade.
- Log do SFC não despeja mais todas as linhas de percentual quando o resumo não é reconhecido.

## 7.1.4 — 26/12/2026

- Otimização reconhece “Total de espaço fragmentado” e pula desfragmentação quando fragmentação é de até 1%.
- Saída do defrag.exe é lida com codificação OEM 850 e o log guarda só linhas relevantes em caso de falha de leitura.

## 7.1.3 — 26/12/2026

- Reparo DISM/SFC mostra resultado interpretado de cada etapa e tempo total.
- Progresso de DISM/SFC usa minutos e segundos.
- Laudo remove horário inútil, fabricante hexadecimal da RAM, contador vazio e gateway IPv6.
- Discos separam erros de leitura/escrita e usam percentual em pt-BR.
- Bateria lê o HTML atual do Windows e mostra saúde/desgaste no console sem linha crua do powercfg.
- Windows Update interpreta códigos de download/instalação e mostra resultado por atualização.
- Flush DNS/ARP/NetBIOS sem saída crua do Windows.
- Análise de fragmentação registra a saída no log quando o percentual não é reconhecido.

## 7.1.2 — 26/12/2026

- Ping calcula a perda pelas respostas quando o Windows não devolve o percentual no formato esperado.
- Análise de HDD reconhece “espaço fragmentado total” e desfragmentação usa defrag.exe com código conferido e detalhes no log.
- Interface avisa quando a política de Widgets também é protegida pelo Windows.

## 7.1.1 — 26/12/2026

- Diagnóstico de rede mostra ping resumido em uma linha.
- Otimização lê a fragmentação total do HDD e pula desfragmentação desnecessária.
- Atualizações recentes têm limite de espera e datas sem horário zerado.
- Interface trata valores protegidos do Windows sem sucesso falso e usa política para Widgets quando necessário.
- DISM/WinSxS mostra tempo decorrido no progresso e duração final em minutos e segundos.

## 7.1.0 — 26/12/2026

- Novo letreiro DOMTECH em moldura dupla alinhada.
- Corrige estado inicial vazio que impedia Desempenho Máximo e limpeza de interface.
- Diagnóstico de rede sem falsa falha de DNS, sem enxurrada de IPv6 e com DHCP em português.
- Laudo, discos e bateria com datas, contadores e resumo mais limpos.
- Windows Update com busca e instalação reais pela API do sistema.
- Logs mostram as últimas linhas e selecionam a sessão atual.
- Otimização de volumes sem saída detalhada e sem desfragmentar HDD já otimizado.
- DISM, SFC e WinSxS com progresso em uma única linha e resumo final limpo.
- Winget confere novamente após atualizar e separa confirmado, pendente e falha.
- Chave OEM pode ser copiada sem aparecer na tela.
- Confirmações digitadas aceitam maiúsculas ou minúsculas.

## 7.0.4 — 26/12/2026

- Corrige a codificação dos acentos na saída do Winget quando um pacote é repetido sem elevação.

## 7.0.3 — 26/12/2026

- Corrige o resumo do Winget, que podia contar falhas como sucessos por causa da saída capturada do comando.
- Pacotes instalados no escopo do usuário são repetidos automaticamente sem elevação quando o Winget retorna `0x8A15007D`.

## 7.0.2 — 26/12/2026

- Atualização do Winget agora é feita um aplicativo por vez, com progresso e resultado individual.
- Resumo final mostra quantos aplicativos atualizaram e quais falharam.
- Códigos negativos do Windows também são exibidos em hexadecimal.

## 7.0.1 — 26/12/2026

- Remove a barra de progresso azul do teste de conexão que permanecia na tela.
- Teste de internet mais rápido, com limite de 3 segundos.
- Winget volta a exibir progresso de download e instalação.

## 7.0.0 — 26/12/2026

- Reescrita do Console Omni DomTech a partir da análise da versão 6.8.0.0.
- Wrapper nativo Windows x64 com ícone original, manifesto de administrador e metadados 7.0.0.0.
- Menu expandido de 19 para 23 ações, agrupado por finalidade.
- Logs, estado persistente, backup de interface e plano de energia anterior.
- Validações de administrador, Winget, internet, bateria, mídia de armazenamento e códigos de saída.
- Laudo técnico ampliado e com proteção de dados sensíveis.
- Limpezas e resets protegidos por confirmação.
- Correções de português, acentuação e mensagens de resultado.
