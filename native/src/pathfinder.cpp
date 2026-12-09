#include "pathfinder.h"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>
#include <functional>
#include <queue>
#include <utility>

using namespace godot;

void ImPathfinder::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_graph", "positions", "weights", "is_point", "offsets", "neighbors", "wrap_width"),
			&ImPathfinder::set_graph);
	ClassDB::bind_method(D_METHOD("set_owners", "owners"), &ImPathfinder::set_owners);
	ClassDB::bind_method(D_METHOD("has_point", "pid"), &ImPathfinder::has_point);
	ClassDB::bind_method(D_METHOD("find_path", "from", "to", "ok_owner", "hostile_owner", "known", "explores", "zoc", "prev"),
			&ImPathfinder::find_path);
}

void ImPathfinder::set_graph(const PackedVector2Array &positions, const PackedFloat32Array &weights,
		const PackedByteArray &is_point, const PackedInt32Array &offsets, const PackedInt32Array &neighbors,
		float wrap) {
	const int64_t n = positions.size();
	px.assign(n, 0.0f);
	py.assign(n, 0.0f);
	weight.assign(n, 1.0f);
	present.assign(n, 0);
	for (int64_t i = 0; i < n; i++) {
		px[i] = positions[i].x;
		py[i] = positions[i].y;
		if (i < weights.size()) {
			weight[i] = weights[i];
		}
		if (i < is_point.size()) {
			present[i] = is_point[i];
		}
	}
	first.assign(n + 1, 0);
	for (int64_t i = 0; i <= n && i < offsets.size(); i++) {
		first[i] = offsets[i];
	}
	links.assign(neighbors.size(), 0);
	for (int64_t i = 0; i < neighbors.size(); i++) {
		links[i] = neighbors[i];
	}
	wrap_width = wrap;
	g.assign(n, 0.0f);
	came.assign(n, -1);
	visit.assign(n, 0);
	closed.assign(n, 0);
	stamp = 0;
	if (owner.size() != (size_t)n) {
		owner.assign(n, 0);
	}
}

void ImPathfinder::set_owners(const PackedInt32Array &owners) {
	owner.assign(owners.size(), 0);
	for (int64_t i = 0; i < owners.size(); i++) {
		owner[i] = owners[i];
	}
}

bool ImPathfinder::has_point(int p) const {
	return p >= 0 && (size_t)p < present.size() && present[p] != 0;
}

float ImPathfinder::dist(int a, int b) const {
	float dx = std::fabs(px[a] - px[b]);
	if (wrap_width > 0.0f && dx > wrap_width * 0.5f) {
		dx = wrap_width - dx; // pela emenda do mundo
	}
	const float dy = py[a] - py[b];
	return std::sqrt(dx * dx + dy * dy);
}

bool ImPathfinder::allowed(int p, const uint8_t *ok, int64_t ok_n, const uint8_t *hostile, int64_t hostile_n,
		const uint8_t *known, int64_t known_n, bool explores) const {
	const int o = (size_t)p < owner.size() ? owner[p] : 0;
	if (o < 0 || o >= ok_n || ok[o] == 0) {
		return false;
	}
	if (explores || known_n == 0) {
		return true;
	}
	if (p < known_n && known[p] != 0) {
		return true;
	}
	return o > 0 && o < hostile_n && hostile[o] != 0; // Terra Incógnita só na terra de inimigos
}

PackedInt32Array ImPathfinder::find_path(int from, int to, const PackedByteArray &ok_owner,
		const PackedByteArray &hostile_owner, const PackedByteArray &known, bool explores, const PackedByteArray &zoc,
		int prev) {
	PackedInt32Array out;
	if (!has_point(from) || !has_point(to)) {
		return out;
	}
	const uint8_t *ok = ok_owner.ptr();
	const uint8_t *hostile = hostile_owner.ptr();
	const uint8_t *kn = known.ptr();
	const uint8_t *zc = zoc.ptr();
	const int64_t ok_n = ok_owner.size(), hostile_n = hostile_owner.size(), kn_n = known.size(), zc_n = zoc.size();
	if (!allowed(to, ok, ok_n, hostile, hostile_n, kn, kn_n, explores)) {
		return out;
	}
	if (from == to) {
		return out;
	}
	if (++stamp == 0) { // deu a volta no contador: zera as marcas
		std::fill(visit.begin(), visit.end(), 0);
		std::fill(closed.begin(), closed.end(), 0);
		stamp = 1;
	}
	using Item = std::pair<float, int>; // (f, ponto)
	std::priority_queue<Item, std::vector<Item>, std::greater<Item>> open;
	visit[from] = stamp;
	g[from] = 0.0f;
	came[from] = -1;
	open.push({ dist(from, to), from });
	bool found = false;
	while (!open.empty()) {
		const int x = open.top().second;
		open.pop();
		if (closed[x] == stamp) {
			continue; // entrada velha da fila
		}
		closed[x] = stamp;
		if (x == to) {
			found = true;
			break;
		}
		const bool x_zoc = x < zc_n && zc[x] != 0;
		for (int32_t k = first[x]; k < first[x + 1]; k++) {
			const int n = links[k];
			if (n < 0 || (size_t)n >= present.size() || !present[n] || closed[n] == stamp) {
				continue;
			}
			if (x_zoc && n < zc_n && zc[n] != 0 && !((x == from && n == prev) || (n == from && x == prev))) {
				continue; // entre duas províncias da zona de controle não se anda
			}
			if (!allowed(n, ok, ok_n, hostile, hostile_n, kn, kn_n, explores)) {
				continue;
			}
			const float ng = g[x] + dist(x, n) * weight[n];
			if (visit[n] != stamp || ng < g[n]) {
				visit[n] = stamp;
				g[n] = ng;
				came[n] = x;
				open.push({ ng + dist(n, to), n });
			}
		}
	}
	if (!found) {
		return out;
	}
	std::vector<int32_t> rev;
	for (int p = to; p != from && p >= 0; p = came[p]) {
		rev.push_back(p);
	}
	out.resize((int64_t)rev.size());
	for (size_t i = 0; i < rev.size(); i++) {
		out.set((int64_t)i, rev[rev.size() - 1 - i]);
	}
	return out;
}
