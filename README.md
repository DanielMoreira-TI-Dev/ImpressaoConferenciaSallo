# Impressao de Etiquetas Sallo

Programa local para Windows feito com Electron. Ele abre como aplicativo instalado na maquina.

## Como rodar em desenvolvimento

```powershell
npm install
npm start
```

## Como gerar o instalador

```powershell
npm run electron:build
```

O instalador fica na pasta `dist-atualizado`.

## Modos

- `Livre`: editor simples estilo WordPad para escrever qualquer etiqueta.
- `Conferencia OP`: informe a OP e a quantidade de volumes para gerar etiquetas em sequencia, como `1/20`, `2/20`, `3/20`.
- `Volumes`: informe um titulo e a quantidade para gerar etiquetas `1/5`, `2/5`, `3/5`.
- O tamanho da etiqueta fica fixo em `10 cm x 6,5 cm`.

## Impressao direta

A tela inicial mostra so os modos de etiqueta e a previa. A impressora fica em `Configuracao`, protegida por senha.

1. Clique em `Configuracao`.
2. Informe a senha. A senha padrao e `sallo` e pode ser alterada nessa mesma tela.
3. Informe o endereco da impressora Zebra (IP, hostname ou nome Windows) e clique em `Salvar endereco`.
4. Feche a configuracao e use `Imprimir`.
5. O programa envia direto para o endereco salvo, sem abrir a janela de impressao do Windows.

Se o endereco for um IP e existir um driver Windows apontando para ele, a impressao usa esse driver. Se nao existir, o programa envia a etiqueta direto na porta `9100`.

## Servico de bloqueio A4

O instalador registra o servico `EtiquetasSallo-ZebraA4Guard`. Ele fica rodando em segundo plano, vigia a Zebra configurada e:

- cancela trabalhos em papel A4 (e folhas grandes equivalentes);
- mostra um aviso na tela se alguem tentar mandar A4 nessa impressora.

A configuracao compartilhada fica em `%ProgramData%\EtiquetasSallo\config.json`. O log do guarda fica em `%ProgramData%\EtiquetasSallo\zebra-a4-guard.log`.
