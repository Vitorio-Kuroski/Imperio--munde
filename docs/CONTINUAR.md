# Nota de passagem: continuar o trabalho numa sessão nova

Atualizada em 08/12/2026. Leia antes o `CLAUDE.md`, que descreve todos os sistemas do jogo; aqui fica
só o que não está nele (quem é o usuário, regras de trabalho, como testar e o que está em aberto).

## Quem é o usuário e o que ele quer
- Fala português do Brasil; responda em português.
- Objetivo declarado: **usar os arquivos do EU4 para deixar o jogo absolutamente idêntico ao
  original** (regras, telas, mapa). Sempre que possível use os arquivos do EU4 (.gui, .gfx, defines,
  common/, history/, map/) em vez de inventar; quando algo for aproximação, diga claramente
  (no `CLAUDE.md` com "APROXIMAÇÃO").
- Joga no PC e no celular (APK Android gerado pelo GitHub Actions) e importa o EU4 dentro do jogo
  ("Pasta do EU4..." na tela de opções). Depois de mudar um importador, lembre-o de importar de novo.
- A instalação do EU4 dele fica em `C:\Users\vitor\Downloads\JOGOS\Europa Universalis IV`.

## Repositório e regras de trabalho
- `Vitorio-Kuroski/Imperio--munde`, branch `ccr-f1dcb778-z4rh1h` (o PR #1 já foi mesclado; os
  commits seguem nesse branch, sem PR novo, a menos que ele peça). Push:
  `git push -u origin ccr-f1dcb778-z4rh1h`. Cada push roda o workflow "APK Android"; confira se passou.
  Pergunte antes de fazer o push.
- Godot 4.7.2 (projeto e CI). Python 3 com pillow, numpy, scipy para `tools/`.
- **Nunca commitar dados da Paradox**: `data/eu4/` e `assets/eu4/` estão no .gitignore. Nunca
  commitar `tools/data/raw/`. Também ficam fora os arquivos soltos do usuário na raiz (imagens .png/.dds
  de outros projetos).
- Antes de commitar, apague os scripts de teste (`scripts/_t*.gd`, `scripts/_test_import.gd` e os
  `.uid` deles). Os `.uid` dos scripts e shaders de verdade **vão para o git** (o Godot 4.4+ os usa
  para achar os arquivos; o `main.tscn` aponta o main.gd pelo uid); os `.import` ficam fora
  (.gitignore: o CI reimporta).
- Mensagens de commit em português, terminando com
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- **Os dois importadores têm de gerar a mesma saída**: `tools/import_eu4.py` (grava em `data/eu4/`
  e `assets/eu4/`) e `scripts/eu4_importer.gd` (dentro do jogo, grava em `user://eu4/`). Toda mudança
  vai nos dois, e a saída é comparada (JSON por conteúdo, PNG pixel a pixel; os centros das
  províncias podem diferir em 0,1 por arredondamento; as imagens que o Godot decodifica — DDS, TGA:
  ícones, bandeiras, telas, colormaps — diferem do Pillow em até ±1 de cor, o que é aceito).
- Mantenha o `CLAUDE.md` atualizado a cada recurso novo (é a documentação do projeto) e o README
  quando mudar como rodar ou os controles.

## O computador do usuário
- Projeto em `C:\Users\vitor\Imperio--munde`. Godot em `C:\Users\vitor\godot\`
  (`Godot_v4.7.2-stable_win64.exe` e `_console.exe`); a pasta **não está no PATH**: use o caminho
  completo (`& "C:\Users\vitor\godot\Godot_v4.7.2-stable_win64.exe" --path .`).
- A placa do PC (Intel HD 4600) só roda o renderizador de compatibilidade, como o celular: use
  `--rendering-driver opengl3` nas capturas. Limite de 8 texturas por shader (ver o `CLAUDE.md`).
- Python 3.14 com pillow/numpy/scipy (comando `python`, não `python3`).
- Na instalação do EU4 **não existe `gfx/map`**: as texturas do mapa estão em `map/terrain/`
  (`map_overlay_tile.dds`, `Fogofwar.dds`, colormaps, `atlas0.dds`, `water_border.dds`,
  `border*.dds`, `waternormal.bmp`...) e os shaders em `gfx/FX/` (`pdxmap.shader`,
  `pdxwater.shader`, `standardfuncsgfx.fxh`).

## Como testar
- Checar erros de script: `godot --headless --editor --path . --quit-after 50`.
- Importador Python: `python tools/import_eu4.py "<pasta do EU4>"`.
- Importador do jogo sem interface: um `scripts/_test_import.gd` (extends SceneTree) que cria
  `Eu4Importer`, chama `add_source(pasta)` e `run()` e imprime `error`/`status`; rodar com
  `godot --headless --path . -s res://scripts/_test_import.gd -- "<pasta do EU4>"`.
- Capturas de tela: um `scripts/_t.gd` (extends SceneTree) que instancia `main.tscn`, espera uns
  quadros, chama `main._start_game("TAG")`, mexe na câmera (`main.camera.set_height(...)`,
  `main.camera.position`) e salva `root.get_texture().get_image().save_png(...)`. Rodar com
  `Godot_v4.7.2-stable_win64_console.exe --path . --rendering-driver opengl3 --resolution 1366x768 -s res://scripts/_t.gd`.
  No headless o RichTextLabel não monta as linhas (get_line_count = 0): dicas só com a tela ligada.
- Avançar o tempo nos testes com `main.clock._advance_day()` (emitir `month_passed` à mão não muda
  a data).

## O que foi feito por último (já commitado)
Frota: navios, limite naval, marinheiros, construir, navegar, exploradores, combate naval, transporte
de exércitos, almirantes, bloqueio e os efeitos dele, IA da frota e IA que transporta exércitos por
mar. Antes: eventos do EU4, salvar/carregar, tela de carregamento, minimapa, IA (guerra, paz,
diplomacia, construção, espionagem, conquistadores), rebeldes, espionagem, desejo de liberdade,
sucessão, estamentos e o fim do mês mais leve. Detalhes no `CLAUDE.md`.

## Em aberto
1. **Aba Decisões: quebra de linha da dica** (`Eu4Tooltip._render`, commit "Aba Decisões: dicas como
   no EU4 (em andamento)"). O RichTextLabel quebra a linha antes de cada trecho colorido que segue um
   texto terminado em espaço ("Administrative Technology at least" / "18", "Owns core province:" /
   "Stockholm") e o texto passa da borda direita. O texto que chega está certo. Ideias: montar um
   BBCode só (`append_text`) em vez de add_text/push_color por pedaço, ou medir a largura pela fonte.
   Depois conferir as outras capturas do EU4 (dicas de requisitos/efeitos e de política) e atualizar o
   `CLAUDE.md`. Script de teste fora do repositório: `C:\Users\vitor\godot\_t_decisoes.gd` (copie para
   `scripts/_t.gd`; grava d1.png/d2.png em `C:\Users\vitor\AppData\Local\Temp\claude\shots\`;
   capturas do EU4 para comparar: c1.png, c2.png). Aproximações conhecidas: ordem das linhas de
   requisitos e de modificadores segue o arquivo (o EU4 reordena); cor bom/ruim e lista de absolutos
   vêm de listas do projeto.
2. **Visual do mapa do EU4**:
   - água: o `pdxwater.shader` é 3D; no 2D o jogo usa o `colormap_water` + profundidade. Falta uma
     aproximação melhor (ondas animadas com `waternormal.bmp`, `water_border.dds` na costa);
   - colormaps por estação (`map/seasons.txt`; hoje só o de verão) e texturas de detalhe do terreno
     (`atlas0.dds` 2048² em ladrilhos + `atlas_normal0.dds`, ver `sample_terrain`/`calculate_index`
     no `pdxmap.shader`). Cuidado com o limite de 8 texturas;
   - bordas do EU4 (`border0..7.dds`, `border*corner.dds`): hoje são linhas do shader.
3. **Ainda não existem** (ver também "Ainda NÃO existem" no `CLAUDE.md`): painel do EU4 da frota,
   alcance de visão exato e a IA respeitando a névoa (`FOG_OF_WAR_FORGET_CHANCE`), escolha de
   mercadores e da capital comercial, navios leves no comércio, estados e colônias, ícones dos traços
   dos generais, eventos para a IA por MTTH/pulso, IA que toma decisões e adota políticas, agendas e
   terras dos estamentos, desastres, pretendentes e fim de uniões por sucessão, placar pelo bloqueio,
   a lista de jogos salvos na escolha de país e o salvamento automático, marcadores de outras datas
   (o mapa é importado em 1444), tréguas de 1444 (ex. Hungria–Otomanos).
