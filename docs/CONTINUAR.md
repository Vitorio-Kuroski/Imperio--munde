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

- C++ (GDExtension): MinGW-w64 (WinLibs, GCC 16.2) em `C:\Users\vitor\tools\mingw64` e SCons pelo pip;
  como compilar está no `CLAUDE.md` ("Parte em C++"). O disco C: tem pouco espaço livre (~4 GB).
- Git sem nome/e-mail configurados neste PC: os commits usam
  `git -c user.name="Claude" -c user.email="noreply@anthropic.com" commit ...` (como os anteriores).

## Como testar
- Medir o tempo de cada sistema por mês: copie `C:\Users\vitor\godot\_t_medir.gd` para `scripts/_t.gd` e rode
  `Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://scripts/_t.gd -- FRA`.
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

## Estado do repositório (08/12/2026)
Tudo commitado e enviado: `8d9c46b` (mundo que dá a volta + C++), `4cc6e91` (eventos e condições para
as missões) e o commit da documentação depois deles. Ao clonar em outro lugar, rode
`git submodule update --init` (o godot-cpp). Os binários do C++ (`bin/*.dll`, `*.so`, `*.a`) não vão
para o git: compile de novo (ver "Parte em C++" no `CLAUDE.md`); sem eles o jogo usa o GDScript.
- Confira o workflow "APK Android" do último push: foi a 1ª vez que ele compila o C++ para Android
  (NDK do runner, `ndk_version` = pasta de `$ANDROID_NDK_LATEST_HOME`); se falhou, o APK não saiu.
- Os arquivos soltos do usuário na raiz (`icone_*.png/.dds`, `previa_*.png`, `relatorio_*.png`) nunca
  entram nos commits.

## O que foi feito na sessão de 08/12/2026 (detalhes no `CLAUDE.md`)
1. **Mundo que dá a volta** (`scripts/map_wrap.gd`, `MapCamera.wrap_x`/`views`, `MapView.wrap_point`):
   cópia do mundo numa SubViewport perto da emenda; **bordas ligadas** (`MapView._link_seam`, 21 pares
   no Pacífico), distâncias pela emenda (`MapView.wrap_distance`, `scripts/wrap_astar.gd`), caminhos,
   setas e rotas de comércio desenhados pela emenda (`unwrap_path`/`copy_offsets`).
2. **C++ pela GDExtension** (`native/`, ver "Parte em C++" no `CLAUDE.md`): `ImPathfinder`, a busca de
   caminho de exércitos e frotas (resultados idênticos ao AStar2D; frotas 47× mais rápidas; mês da
   França 4,7 → 3,4 s). Medido depois: a busca em C++ leva só ~0,7 ms/mês — **dividir entre núcleos
   não vale a pena**; o que pesa agora é GDScript: eventos ~700 ms/mês, barra superior refeita todo dia
   ~400 ms, preparação de cada busca (`hostile_zoc`, máscaras) ~105 ms, economia ~300 ms.
3. **Eventos** (o usuário notou que aconteciam poucos: França tinha 2 em 2 anos; agora 8 em 4):
   gatilhos do common/on_actions (`Events.on_action`: on_startup, sucessão pelo sinal
   `Succession.action`, cercos), ~30 condições novas, `add_opinion`, marcas de província, dia do pulso.
4. **Preparação das missões** (o usuário pediu para NÃO fazer as missões ainda: dependem de sistemas que
   faltam). `tools/missoes_faltam.py` conta nas 4809 missões o que o jogo não avalia e a ordem que mais
   destrava: avaliáveis 10% → 31%. Feito: `scripts/eu4_script.gd` (prontos com `$parâmetros`,
   `[[x] ]`, script em texto), variáveis e `while`, escopo de área/região nas condições, súditos não
   soberanos (`CasusBelli.holders`: `is_voluntary = no`, conforme o wiki "Subject type modding"),
   frota/exército/rivais nas condições, `has_government_attribute` (estava na lista de sempre falso).

## Em aberto (na ordem que o usuário vinha seguindo)
1. **Continuar a lista das missões** — próximo: `add_province_modifier` (509 missões; common/event_modifiers,
   somado às províncias como os `modifiers` do histórico — ver `MapView.province_modifier`), depois
   add_casus_belli, add_trade_modifier, total_development, is_strongest_trade_power, trade_share,
   add_power_projection (sistema novo), define_advisor, all_owned_province/all_province, add_estate_loyalty,
   religious_unity... Rode `python tools/missoes_faltam.py "C:\Users\vitor\AppData\Roaming\Godot\app_userdata\Imperium Mundi\eu4" .`
   antes e depois de cada item. Regra do usuário: tirar as regras dos arquivos/wiki do EU4, não inventar
   (o critério de "não soberano" só ficou certo depois de ler o wiki que ele mandou).
2. **Desempenho em GDScript** (o usuário escolheu C++, mas o ganho maior agora é de algoritmo):
   barra superior refeita só quando muda; `hostile_zoc`/máscaras em cache por país e dia; eventos.
   Medidor: `C:\Users\vitor\godot\_t_medir.gd`.
3. **Aba Decisões: quebra de linha da dica** (`Eu4Tooltip._render`, commit "Aba Decisões: dicas como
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
4. **Visual do mapa do EU4**:
   - água: o `pdxwater.shader` é 3D; no 2D o jogo usa o `colormap_water` + profundidade. Falta uma
     aproximação melhor (ondas animadas com `waternormal.bmp`, `water_border.dds` na costa);
   - colormaps por estação (`map/seasons.txt`; hoje só o de verão) e texturas de detalhe do terreno
     (`atlas0.dds` 2048² em ladrilhos + `atlas_normal0.dds`, ver `sample_terrain`/`calculate_index`
     no `pdxmap.shader`). Cuidado com o limite de 8 texturas;
   - bordas do EU4 (`border0..7.dds`, `border*corner.dds`): hoje são linhas do shader.
5. **Ainda não existem** (ver também "Ainda NÃO existem" no `CLAUDE.md`): painel do EU4 da frota,
   alcance de visão exato e a IA respeitando a névoa (`FOG_OF_WAR_FORGET_CHANCE`), escolha de
   mercadores e da capital comercial, navios leves no comércio, estados e colônias, ícones dos traços
   dos generais, eventos para a IA por MTTH/pulso, IA que toma decisões e adota políticas, agendas e
   terras dos estamentos, desastres, pretendentes e fim de uniões por sucessão, placar pelo bloqueio,
   a lista de jogos salvos na escolha de país e o salvamento automático, marcadores de outras datas
   (o mapa é importado em 1444), tréguas de 1444 (ex. Hungria–Otomanos).
