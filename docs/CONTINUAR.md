# Nota de passagem: continuar o trabalho numa sessão nova

Atualizada em 15/12/2026. Leia antes o `CLAUDE.md`, que descreve todos os sistemas do jogo; aqui fica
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

## Estado do repositório (15/12/2026)
- **Commits locais ainda NÃO enviados**: 32 desde `afa4797` (`git status -sb` mostra "ahead N"). O
  usuário respondeu "ainda não" ao push — pergunte de novo antes de enviar. Depois do push, confira o
  workflow "APK Android" (compila o C++ para Android).
- Ao clonar em outro lugar, rode `git submodule update --init` (o godot-cpp). Os binários do C++
  (`bin/*.dll`, `*.so`, `*.a`) não vão para o git: compile de novo (ver "Parte em C++" no `CLAUDE.md`);
  sem eles o jogo usa o GDScript (e as fronteiras voltam a ser desenhadas pelo `map.gdshader`).
- **Os importadores mudaram de novo** (modelos 3D das unidades em gfx/models, mapicons.gui, hre.gui,
  hre_vote.gui, menubar.gui, ícones GFX_emperor_*/GFX_imperial_diet_incident_*, GFX_diplomacy_action_favors e
  _access). O usuário precisa **importar o EU4 de novo** pela tela de opções — lembre-o.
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
- Manda **links da wiki** (ex.: "https://eu4.paradoxwikis.com/Diplomacy") pedindo para comparar com o jogo e
  fazer o que falta. Trabalho grande vai **em passos** ("é uma grande mecânica, você pode dividir em passos"):
  proponha a lista de passos, faça um por vez, faça commit de cada um e termine perguntando se segue para o
  próximo — ele responde "sim" / "sim, passo N". Ler a wiki: `mcp__Claude_Browser__navigate` e
  `javascript_tool` com `document.querySelector('#mw-content-text').innerText`; fórmulas que a página mostra como
  imagem saem do texto-fonte (`fetch('/index.php?title=<Página>&action=raw')`).
- Pediu o comando para rodar o jogo: `& "C:\Users\vitor\godot\Godot_v4.7.2-stable_win64.exe" --path "C:\Users\vitor\Imperio--munde"`.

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

## O que foi feito de 09 a 15/12/2026 (detalhes no `CLAUDE.md`)
1. **Mapa e exércitos**: listras de ocupação e contorno da província selecionada; marcador `unit_mapicon` do
   EU4, exércitos juntos num marcador, seleção por área, dividir; bonecos 3D animados das unidades do EU4
   (`UnitModels`, `UnitLayer3D`), na posição da unidade do `positions.txt`, em círculo quando juntos.
2. **Regras pela wiki**: devastação/saque/terra arrasada, surtida/exílio/unir exércitos, núcleos (alcance,
   eficiência administrativa, abandonar), culturas (união cultural, castigos por grupo, conversão), estados
   (manutenção pela distância, prosperidade com devastação).
3. **Sacro Império em 6 passos** (`HRE`, `Eu4HreView`): autoridade e reformas, eleição, defesa/banimento/território
   ilegal, cidades livres/eleitorado/entrar/sair, a tela hre.gui (normal e com as ligas, pelos prints do usuário),
   ligas religiosas e incidentes; botões redondos do Império e do papado ao lado do minimapa.
4. **Diplomacia (páginas Diplomacy, Diplomatic feedback, Alliance, Relations, Vassal)**, em passos:
   aceitação da paz pela IA com as razões DIPLO_* (como o print do usuário); 1 confiança (`Trust`); 2 favores e
   chamado às armas (`Favors`); 3 províncias de interesse, atitude manual e painel de feedback (`Interests`);
   4 acesso militar, bases da frota, aviso, vassalagem, marca, ameaçar com guerra, impor a paz (`Access`);
   5 ações econômicas: presente, subsídios, transferir poder comercial, embargo, partilha de conhecimento,
   vender província e navios (`EconDiplo`).

## Em aberto (na ordem sugerida)
1. **Diplomacia, passos que faltam** (o usuário aprova cada um com "sim"):
   - passo 6: reputação diplomática com os efeitos (wiki Diplomacy#Diplomatic reputation), número de relações
     na tela (num_relations_*), grandes potências e hegemonia;
   - passo 7: o resto da aba Diplomatic feedback e a IA usando as ações novas (acesso, vassalagem, presentes,
     subsídios, embargos, ameaçar com guerra, pedir favores, trocar favores);
   - ainda fora: direcionar comércio (precisa de mercadores escolhidos), oferecer empréstimo (personalidades
     do governante), pedir parente como herdeiro, promessa de terras no chamado às armas, o jogador ser
     perguntado nos chamados da IA.
2. **Sacro Império**: a autoridade imperial no print do EU4 dá +0,26/mês (príncipes +0,21) e a nossa conta dá
   +0,16 — falta outro print para achar a regra; o protestantismo ainda não se espalha (as ligas só começam pelos eventos).
3. **Visual do mapa** (bordas de guerra já feitas): de longe as fronteiras entre países do EU4 são um pouco mais escuras que as divisas de
   províncias; gelo no mar, reforço da neve nas cristas, monção, árvores, brilho/ondas dos rios; listras de
   núcleos (modo diplomacia) e religião (modo religião) na `OccupationLayer`.
4. **Missões** (`python tools/missoes_faltam.py "C:\Users\vitor\AppData\Roaming\Godot\app_userdata\Imperium Mundi\eu4" .`):
   add_casus_belli, add_trade_modifier, add_power_projection (sistema novo), define_advisor,
   all_owned_province/all_province, add_estate_loyalty, religious_unity, reform_level, hre_size... O
   usuário pediu para NÃO fazer as missões em si ainda.
5. **Desempenho** (em C++ quando for laço pesado): barra superior refeita todo dia, `hostile_zoc`/máscaras por
   busca, eventos, economia. Medidor: `C:\Users\vitor\godot\_t_medir.gd`.
6. **Aba Decisões: quebra de linha da dica** (`Eu4Tooltip._render`). Script de teste:
   `C:\Users\vitor\godot\_t_decisoes.gd`.
7. **Ainda não existem** (ver também "Ainda NÃO existem" no `CLAUDE.md`): painel do EU4 da frota, alcance de
   visão exato e a IA respeitando a névoa, escolha de mercadores e da capital comercial, colônias, centralizar
   estado e progresso das reformas de governo, eventos para a IA por MTTH/pulso, IA que toma decisões e adota
   políticas, agendas e terras dos estamentos, desastres, pretendentes, personalidades do governante,
   salvamento automático, marcadores de outras datas.

- **Objetivo futuro: compatibilidade com mods do EU4.** Compatibilidade com mods do EU4 (objetivo futuro do usuário, registrado em 15/12/2026): o importador junta "jogo base + lista de mods" como o EU4 — arquivo do mod com o mesmo nome substitui o do jogo, arquivo novo soma, `replace_path` do .mod apaga a pasta do jogo base, a ordem de carregamento decide —; mapas novos entram pelo mesmo caminho (provinces.bmp, definition.csv, area.txt...). Primeiro caso de teste: o mod 1356 unificado do usuário. Limites: comandos de script que o jogo ainda não entende são ignorados (quanto mais do EU4 o jogo cobrir, mais mods funcionam), aproximações do motor valem também para os mods, mods de interface que renomeiam elementos dos .gui quebram as telas que dependem desses nomes, e mods grandes pesam nos eventos.
