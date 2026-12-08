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

namespace godot {

class ImBorders : public RefCounted {
	GDCLASS(ImBorders, RefCounted)

protected:
	static void _bind_methods();

public:
	// ids: bytes da imagem dos ids (bpp bytes por pixel, R = byte baixo, G = alto); is_sea: 1 por id.
	// Devolve {"vertices": PackedVector2Array, "uvs": PackedVector2Array (x = id da esquerda, y = da
	// direita), "colors": PackedColorArray (rg = normal da esquerda ÷ 2 em 0..1, b = lado 0/1),
	// "indices": PackedInt32Array, "lines": número de linhas, "points": número de pontos}.
	Dictionary build(const PackedByteArray &ids, int w, int h, int bpp, const PackedByteArray &is_sea,
			float tolerance);
};

} // namespace godot
