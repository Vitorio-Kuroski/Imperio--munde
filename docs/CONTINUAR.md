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

## Estado do repositório (08/12/2026, fim do dia)
- **Commits locais ainda NÃO enviados**: todos desde `2bcb9ba` (`git status -sb` mostra quantos:
  "ahead N"; eram 15 no fim de 08/12). O usuário ainda não respondeu se pode fazer o push — pergunte antes. Depois do push,
  confira o workflow "APK Android" (ele compila o C++ para Android: agora há `native/src/borders.cpp`
  além do pathfinder).
- Ao clonar em outro lugar, rode `git submodule update --init` (o godot-cpp). Os binários do C++
  (`bin/*.dll`, `*.so`, `*.a`) não vão para o git: compile de novo (ver "Parte em C++" no `CLAUDE.md`);
  sem eles o jogo usa o GDScript (e as fronteiras voltam a ser desenhadas pelo `map.gdshader`).
- **Os importadores mudaram** (texturas novas do mapa: atlas, colormaps das estações, água, bordas,
  rios; `terrain_idx.png` agora em resolução inteira). O usuário precisa **importar o EU4 de novo**
  pela tela inicial do jogo — lembre-o. No PC dele as texturas já estão em `user://eu4` (gravadas
  pelos testes), mas o celular precisa reimportar.
- Os arquivos soltos do usuário na raiz (`icone_*.png/.dds`, `previa_*.png`, `relatorio_*.png`) nunca
  entram nos commits.

## Como o usuário trabalha agora (importante)
- Pediu: **"lembre-se de usar linguagem C++"** — o que for pesado (laços por pixel/província/país, IA,
  cálculos grandes) vai para o GDExtension em `native/src/`, com o GDScript (ou o comportamento antigo)
  de reserva quando a biblioteca não existe (`ClassDB.class_exists`). Depois de mudar o C++, recompile
  (`$env:PATH = "C:\Users\vitor\tools\mingw64\bin;$env:PATH"; cd native; python -m SCons
  platform=windows use_mingw=yes target=template_debug -j2`, segundos) — a DLL nova só vale num Godot
  aberto depois.
- Manda **capturas do EU4** (às vezes do mod 1356 dele) para comparar com o nosso. Meça as cores e
  tamanhos nas capturas (Python/Pillow, pixel a pixel) e compare com uma captura nossa do mesmo lugar
  (o `_t.gd` de capturas abaixo); o que vier de medida em captura (não dos arquivos) é APROXIMAÇÃO e
  o `CLAUDE.md` diz de onde veio.
- Usa a **wiki oficial** (eu4.paradoxwikis.com) como fonte das regras do motor. O web-fetch é
  bloqueado por um "Client Challenge": leia pelo navegador embutido (`mcp__Claude_Browser__navigate` +
  `get_page_text`/`javascript_tool` com `document.body.innerText`).
- Reclama de demora: responda curto, avise o que está fazendo e não espere testes longos sem dizer.
- Mandou **parar** ("para") uma vez — quando ele pede, pare mesmo que o hook "[continua]" insista.

## Capturas de tela (o que mais usamos nesta sessão)
`scripts/_t.gd` (apague antes de commitar), rodado com
`Godot_v4.7.2-stable_win64_console.exe --path . --windowed --rendering-driver opengl3 -s scripts/_t.gd`:
```gdscript
extends SceneTree
var n := 0
var shots := [["nome", "Nemours", Vector2(0, -4), 0.0, 0]]   # nome, província, deslocamento, fração da altura, modo
var k := 0
func _initialize():
	change_scene_to_file("res://main.tscn")
func _process(_d):
	n += 1
	var m = root.get_node_or_null("Main")
	if m == null: return false
	if n == 60: m._start_game("FRA")
	if n >= 90 and (n - 90) % 30 == 0 and k < shots.size():
		for c in m.get_children():          # esconde a interface, deixa o mundo e o pós-efeito
			if c is CanvasLayer and not (c is MapWrap) and not (c is SeasonPost): c.visible = false
		var s = shots[k]
		m.map.set_map_mode(s[4]); m.map.select(-1)
		var pid := -1
		for q in m.map.provinces:
			if str(q["name"]) == s[1]: pid = int(q["id"])
		var p = m.map.provinces[pid]["center"]
		m.camera.focus((Vector2(p[0], p[1]) + s[2]) * m.MAP_SCALE, s[3])   # 0.0 = zoom máximo
	if n >= 90 and (n - 90) % 30 == 25 and k < shots.size():
		root.get_viewport().get_texture().get_image().save_png("C:/Users/vitor/AppData/Local/Temp/claude/shots/w_%s.png" % shots[k][0])
		k += 1
	if k >= shots.size(): quit()
	return false
```
Para mudar a estação na captura: `m.map.season.set_date(mês, dia)`. Para rodar só o importador do jogo
nas texturas do mapa (grava em `user://eu4`): `Eu4Importer.new()`, `add_source("C:/Users/vitor/Downloads/JOGOS/Europa Universalis IV")`,
`_map_textures(5632, 2048)`. Os shaders do EU4 para consultar ficam em
`C:\Users\vitor\Downloads\JOGOS\Europa Universalis IV\gfx\FX` (`pdxmap.shader`, `pdxwater.shader`,
`border.shader`, `river.shader`, `restorescene.shader`, `standardfuncsgfx.fxh`, `constants.fxh`).

## O que foi feito na 2ª sessão de 08/12/2026 (detalhes no `CLAUDE.md`, seção das texturas do mapa)
1. Missões: `add_province_modifier`, `total_development`, `trade_share`/`is_strongest_trade_power`/escopo
   `home_trade_node`, `num_of_times_improved` (avaliáveis 38%). Vagas de construção do terreno
   (farmlands/grasslands/drylands +1, `Construction.terrain_slots`).
2. **Visual do mapa do EU4** (o usuário pediu "água, cores por estação, detalhe do terreno e bordas"):
   - terreno do atlas (`map.gdshader` = PixelShaderTerrain do `pdxmap.shader`), luz CalculateMapLighting,
     terras sem dono só com o terreno;
   - estações: `SeasonColormap` (colormap da data) e `SeasonPost` (pós-efeito `restorescene.shader`:
     hsv/colorbalance do `seasons.txt` — é o que deixa o EU4 pálido/azulado no inverno), neve
     (ApplySnow pelo `climate.txt`);
   - água: `WaterLayer` + `water.gdshader` (`pdxwater.shader`), costa = borda da água;
   - nomes e divisas dos mares (lagos sem nome);
   - rios com as texturas do `river.shader` e a largura medida nas capturas;
   - **fronteiras em curvas lisas em C++** (`ImBorders`, `native/src/borders.cpp` + `BorderLayer`):
     divisas tiradas dos pixels, suavizadas; faixas da cor de cada país de perto, contínuas em volta de
     cada país (`ImBorders.bands`, refeitas quando muda dono), também na costa;
   - câmera chega ao CAMERA_MIN_HEIGHT do EU4 (o limite antigo de 8× por pixel saiu).
3. Leituras da wiki que ainda não viraram código: devastação, clima/inverno/monção como modificadores,
   porto comercial principal, expandir infraestrutura, teto do custo de mudar a capital (Province e
   Capital: o custo do EU4 soma a diferença de desenvolvimento × desenvolvimento total ÷ 1000, até +500).

## Em aberto (na ordem sugerida)
1. **Visual do mapa — o que as capturas do EU4 do usuário ainda mostram diferente:**
   - **listras de ocupação** (o usuário mandou capturas: listras diagonais na cor do país que ocupa sobre a
     cor do dono, em Caux/Alençon/Maine; também núcleos no modo diplomacia e religião diferente no modo
     religião). Arquivos: `occupation.dds`/`occupation_terrain.dds` e `calculate_secondary(_compressed)`
     do `pdxmap.shader` (OccupationMask a cada 8 px). O controlador está em `War.controller`;
     precisa de uma linha da paleta com a cor do ocupante (o `map.gdshader` está no limite de 8 texturas:
     a máscara de listras pode ser procedural ou ir numa camada à parte);
   - **contorno da província selecionada**: amarelo-alaranjado com brilho (NGraphics
     BORDER_COLOR_SELECTION 1,0/0,8/0,0; GLOW_COLOR do `border.shader`) — dá para fazer na `BorderLayer`
     (linhas cujo left/right é a selecionada);
   - de longe as fronteiras entre países do EU4 são um pouco mais escuras que as divisas de províncias;
   - gelo no mar, reforço da neve nas cristas (pede a altitude no `map.gdshader`, sem vaga de textura),
     monção, árvores, brilho/ondas dos rios.
2. **Continuar a lista das missões** (`python tools/missoes_faltam.py "C:\Users\vitor\AppData\Roaming\Godot\app_userdata\Imperium Mundi\eu4" .`):
   add_casus_belli, add_trade_modifier, add_power_projection (sistema novo), define_advisor,
   all_owned_province/all_province, add_estate_loyalty, religious_unity, reform_level, hre_size... O
   usuário pediu para NÃO fazer as missões em si ainda.
3. **Desempenho** (em C++ quando for laço pesado): barra superior refeita todo dia (~400 ms/mês),
   `hostile_zoc`/máscaras por busca (~105 ms), eventos (~700 ms), economia (~300 ms). Medidor:
   `C:\Users\vitor\godot\_t_medir.gd`.
4. **Aba Decisões: quebra de linha da dica** (`Eu4Tooltip._render`): o RichTextLabel quebra antes de cada
   trecho colorido que segue um texto terminado em espaço. Script de teste:
   `C:\Users\vitor\godot\_t_decisoes.gd`.
5. Regras da wiki ainda não feitas (item 3 da seção acima).
6. **Ainda não existem** (ver também "Ainda NÃO existem" no `CLAUDE.md`): painel do EU4 da frota,
   alcance de visão exato e a IA respeitando a névoa, escolha de mercadores e da capital comercial,
   estados e colônias, eventos para a IA por MTTH/pulso, IA que toma decisões e adota políticas, agendas
   e terras dos estamentos, desastres, pretendentes, salvamento automático, marcadores de outras datas.
