// Fronteiras do mapa em curvas lisas (Imperium Mundi), em C++ pela GDExtension.
// O EU4 desenha as fronteiras como malhas lisas; o provinces.bmp é uma imagem de pixels, então as
// divisas dos pixels saem em degraus. `build` varre a imagem dos ids (R + G × 256), acha as arestas entre
// pixels de províncias diferentes, encadeia-as de junção a junção (cantos onde não passam exatamente 2
// arestas) guardando a província da esquerda e a da direita, suaviza (pontos médios dos degraus, 2 médias
// móveis de 3 pontos com as pontas fixas, Douglas-Peucker) e devolve a malha pronta (fita com a normal
// por vértice). Divisas entre mar e terra ficam de fora (a costa do EU4 é a borda da água).
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>

#include <vector>

namespace godot {

class ImBorders : public RefCounted {
	GDCLASS(ImBorders, RefCounted)

	struct Line {
		std::vector<double> xy; // pontos já suavizados (x, y, x, y...)
		int left, right;
		bool closed;
		int64_t sx, sy, ex, ey; // cantos das pontas (junções), para encadear
	};
	std::vector<Line> lines_;   // todas as divisas (também a costa e as de 1 degrau), guardadas pelo `build`

protected:
	static void _bind_methods();

public:
	// ids: bytes da imagem dos ids (bpp bytes por pixel, R = byte baixo, G = alto); is_sea: 1 por id.
	// Devolve {"vertices": PackedVector2Array, "uvs": PackedVector2Array (x = id da esquerda, y = da
	// direita), "colors": PackedColorArray (rg = normal da esquerda ÷ 2 em 0..1, b = lado 0/1),
	// "indices": PackedInt32Array, "lines": número de linhas, "points": número de pontos}.
	Dictionary build(const PackedByteArray &ids, int w, int h, int bpp, const PackedByteArray &is_sea,
			float tolerance);

	// Faixas da cor de cada país (as fronteiras de perto do EU4): owners[pid] = índice do país dono (0 = nenhum).
	// As divisas entre donos diferentes (também a costa) são encadeadas em volta de cada país, de junção a
	// junção, e cada contorno vira uma fita só do lado de dentro, larga `width` px do mapa, com cantos em
	// esquadro nas junções (sem cortes onde três países se encontram). Devolve {"vertices", "uvs" (x = uma
	// província do país, y = distância à divisa em px do mapa), "indices"}; "colors" (rg = normal para
	// dentro ÷ 8 em 0..1). Com só uma província > 0 em `owners` dá o contorno dela (a seleção).
	Dictionary bands(const PackedInt32Array &owners, float width);
};

} // namespace godot
