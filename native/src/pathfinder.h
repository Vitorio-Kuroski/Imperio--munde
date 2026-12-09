// Busca de caminho pelas províncias (Imperium Mundi), em C++ pela GDExtension.
// Substitui o AStar2D do Army/Navy quando a biblioteca existe: recebe o grafo uma vez (`set_graph`,
// os mesmos pontos, pesos e ligações do AStar2D do GDScript) e os donos das províncias (`set_owners`,
// índice do país em MapView.country_index; 0 = sem dono) e, a cada busca, decide sozinho onde se pode
// entrar, sem o GDScript desligar ponto por ponto (o que custava ~10 ms por busca):
//   pode entrar em p  <=>  ok_owner[dono(p)] e (explora ou sem dados de descoberta ou conhece p ou
//                          hostile_owner[dono(p)])
// e não anda entre duas províncias da zona de controle (`zoc`), salvo de/para `prev` a partir da origem.
// Custo de cada trecho = distância (pela emenda do mundo, se `wrap_width` > 0) × peso do ponto de chegada,
// estimativa = distância: o mesmo que o AStar2D/WrapAStar.
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <cstdint>
#include <vector>

namespace godot {

class ImPathfinder : public RefCounted {
	GDCLASS(ImPathfinder, RefCounted)

	std::vector<float> px, py, weight;
	std::vector<uint8_t> present;      // a província é ponto do grafo
	std::vector<int32_t> first, links; // ligações de p: links[first[p] .. first[p + 1])
	std::vector<int32_t> owner;
	float wrap_width = 0.0f;

	// memória das buscas (reaproveitada; `visit` marca o que vale nesta busca)
	std::vector<float> g;
	std::vector<int32_t> came;
	std::vector<uint32_t> visit, closed;
	uint32_t stamp = 0;

	float dist(int a, int b) const;
	bool allowed(int p, const uint8_t *ok, int64_t ok_n, const uint8_t *hostile, int64_t hostile_n,
			const uint8_t *known, int64_t known_n, bool explores) const;

protected:
	static void _bind_methods();

public:
	void set_graph(const PackedVector2Array &positions, const PackedFloat32Array &weights,
			const PackedByteArray &is_point, const PackedInt32Array &offsets, const PackedInt32Array &neighbors,
			float wrap);
	void set_owners(const PackedInt32Array &owners);
	bool has_point(int p) const;
	PackedInt32Array find_path(int from, int to, const PackedByteArray &ok_owner, const PackedByteArray &hostile_owner,
			const PackedByteArray &known, bool explores, const PackedByteArray &zoc, int prev);
};

} // namespace godot
