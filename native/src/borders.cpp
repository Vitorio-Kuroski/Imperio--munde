// Ver borders.h.
#include "borders.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <cmath>
#include <cstdint>
#include <algorithm>
#include <vector>

using namespace godot;

void ImBorders::_bind_methods() {
	ClassDB::bind_method(D_METHOD("build", "ids", "w", "h", "bpp", "is_sea", "tolerance"), &ImBorders::build);
	ClassDB::bind_method(D_METHOD("bands", "owners", "width"), &ImBorders::bands);
}

namespace {

struct P {
	double x, y;
};

struct Grid {
	const uint8_t *d;
	int w, h, bpp;
	int id(int x, int y) const {
		const int64_t i = ((int64_t)y * w + x) * bpp;
		return d[i] | (d[i + 1] << 8);
	}
	// aresta vertical na coluna de cantos cx (1..w-1), linha de pixels y: entre (cx-1, y) e (cx, y)
	bool v(int cx, int y) const {
		return cx >= 1 && cx <= w - 1 && y >= 0 && y < h && id(cx - 1, y) != id(cx, y);
	}
	// aresta horizontal na linha de cantos cy (1..h-1), coluna de pixels x: entre (x, cy-1) e (x, cy)
	bool hz(int x, int cy) const {
		return cy >= 1 && cy <= h - 1 && x >= 0 && x < w && id(x, cy - 1) != id(x, cy);
	}
};

// as até 4 arestas de um canto: 0 = cima (V em cx, y=cy-1), 1 = baixo (V em cx, y=cy),
// 2 = esquerda (H em x=cx-1, cy), 3 = direita (H em x=cx, cy)
inline bool has_edge(const Grid &g, int cx, int cy, int k) {
	switch (k) {
		case 0: return g.v(cx, cy - 1);
		case 1: return g.v(cx, cy);
		case 2: return g.hz(cx - 1, cy);
		default: return g.hz(cx, cy);
	}
}

void smooth3(std::vector<P> &p, bool closed) {
	const size_t n = p.size();
	if (n < 3) {
		return;
	}
	std::vector<P> q = p;
	for (size_t i = 0; i < n; i++) {
		if (!closed && (i == 0 || i == n - 1)) {
			continue;
		}
		const P &a = p[(i + n - 1) % n];
		const P &c = p[(i + 1) % n];
		q[i].x = (a.x + p[i].x + c.x) / 3.0;
		q[i].y = (a.y + p[i].y + c.y) / 3.0;
	}
	p.swap(q);
}

void dp(const std::vector<P> &p, size_t a, size_t b, double tol2, std::vector<uint8_t> &keep) {
	if (b <= a + 1) {
		return;
	}
	const double dx = p[b].x - p[a].x, dy = p[b].y - p[a].y;
	const double len2 = dx * dx + dy * dy;
	double best = -1.0;
	size_t bi = a;
	for (size_t i = a + 1; i < b; i++) {
		double d2;
		if (len2 < 1e-12) {
			const double ex = p[i].x - p[a].x, ey = p[i].y - p[a].y;
			d2 = ex * ex + ey * ey;
		} else {
			const double cr = (p[i].x - p[a].x) * dy - (p[i].y - p[a].y) * dx;
			d2 = cr * cr / len2;
		}
		if (d2 > best) {
			best = d2;
			bi = i;
		}
	}
	if (best > tol2) {
		keep[bi] = 1;
		dp(p, a, bi, tol2, keep);
		dp(p, bi, b, tol2, keep);
	}
}

} // namespace

Dictionary ImBorders::build(const PackedByteArray &ids, int w, int h, int bpp, const PackedByteArray &is_sea,
		float tolerance) {
	Dictionary out;
	if (w <= 1 || h <= 1 || bpp < 2 || ids.size() < (int64_t)w * h * bpp) {
		return out;
	}
	Grid g{ ids.ptr(), w, h, bpp };
	const uint8_t *sea = is_sea.ptr();
	const int64_t nsea = is_sea.size();
	auto sea_of = [&](int id) { return id >= 0 && id < nsea && sea[id] != 0; };

	std::vector<uint8_t> vdone((size_t)(w + 1) * h, 0), hdone((size_t)w * (h + 1), 0);
	auto vidx = [&](int cx, int y) { return (size_t)y * (w + 1) + cx; };
	auto hidx = [&](int x, int cy) { return (size_t)cy * w + x; };
	auto degree = [&](int cx, int cy) {
		int n = 0;
		for (int k = 0; k < 4; k++) {
			n += has_edge(g, cx, cy, k) ? 1 : 0;
		}
		return n;
	};
	auto done_of = [&](int cx, int cy, int k) -> uint8_t & {
		switch (k) {
			case 0: return vdone[vidx(cx, cy - 1)];
			case 1: return vdone[vidx(cx, cy)];
			case 2: return hdone[hidx(cx - 1, cy)];
			default: return hdone[hidx(cx, cy)];
		}
	};
	// canto do outro lado da aresta k
	auto other_corner = [](int cx, int cy, int k, int &ox, int &oy) {
		ox = cx + (k == 2 ? -1 : (k == 3 ? 1 : 0));
		oy = cy + (k == 0 ? -1 : (k == 1 ? 1 : 0));
	};
	auto opposite = [](int k) { return k ^ 1; };
	// canto em que duas províncias só se tocam pela diagonal (A B / B A): as 4 arestas são da mesma divisa e a
	// linha segue em frente, ligando cima com esquerda e baixo com direita (senão a linha se partia ali)
	auto diag = [&](int cx, int cy) {
		if (cx < 1 || cy < 1 || cx > w - 1 || cy > h - 1) {
			return false;
		}
		const int tl = g.id(cx - 1, cy - 1), tr = g.id(cx, cy - 1), bl = g.id(cx - 1, cy), br = g.id(cx, cy);
		return tl == br && tr == bl && tl != tr;
	};
	// aresta por onde a linha continua num canto, chegando pela aresta `back`; -1 = junção (a linha acaba)
	auto next_edge = [&](int cx, int cy, int back) {
		const int deg = degree(cx, cy);
		if (deg == 2) {
			for (int j = 0; j < 4; j++) {
				if (j != back && has_edge(g, cx, cy, j)) {
					return j;
				}
			}
			return -1;
		}
		if (deg == 4 && diag(cx, cy)) {
			static const int pair[4] = { 2, 3, 0, 1 };
			return pair[back];
		}
		return -1;
	};

	PackedVector2Array verts, uvs;
	PackedColorArray cols;
	PackedInt32Array idx;
	int64_t nlines = 0, npoints = 0;
	const double tol2 = (double)tolerance * tolerance;

	// segue a partir do canto (cx, cy) saindo pela aresta k; devolve os cantos (sem o inicial)
	auto walk = [&](int cx, int cy, int k, int sx, int sy, std::vector<int> &cs, bool &closed) {
		closed = false;
		while (true) {
			done_of(cx, cy, k) = 1;
			int nx, ny;
			other_corner(cx, cy, k, nx, ny);
			cs.push_back(nx);
			cs.push_back(ny);
			if (nx == sx && ny == sy) {
				closed = true;
				return;
			}
			const int nk = next_edge(nx, ny, opposite(k));
			if (nk < 0 || done_of(nx, ny, nk)) {
				return;
			}
			cx = nx;
			cy = ny;
			k = nk;
		}
	};

	lines_.clear();
	auto emit = [&](std::vector<int> &cs, bool closed, int left, int right, bool draw) {
		// cantos -> pontos médios dos degraus (pontas fixas)
		const size_t nc = cs.size() / 2;
		// divisas de 1 degrau (encontros de 3–4 províncias na diagonal) viram um risco reto atravessado na
		// curva: fora (o EU4 não as mostra)
		if (nc < 2) {
			return;
		}
		Line ln;
		ln.left = left;
		ln.right = right;
		ln.closed = closed;
		ln.sx = cs[0];
		ln.sy = cs[1];
		ln.ex = cs[2 * nc - 2];
		ln.ey = cs[2 * nc - 1];
		if (nc < (closed ? 4u : 3u)) {
			for (size_t i = 0; i < nc; i++) {
				ln.xy.push_back(cs[2 * i]);
				ln.xy.push_back(cs[2 * i + 1]);
			}
			lines_.push_back(std::move(ln));
			return;
		}
		std::vector<P> p;
		p.reserve(nc + 1);
		if (!closed) {
			p.push_back({ (double)cs[0], (double)cs[1] });
		}
		for (size_t i = 0; i + 1 < nc; i++) {
			p.push_back({ (cs[2 * i] + cs[2 * i + 2]) * 0.5, (cs[2 * i + 1] + cs[2 * i + 3]) * 0.5 });
		}
		if (!closed) {
			p.push_back({ (double)cs[2 * nc - 2], (double)cs[2 * nc - 1] });
		}
		for (int it = 0; it < 4; it++) {
			smooth3(p, closed);
		}
		// Douglas-Peucker
		std::vector<uint8_t> keep(p.size(), 0);
		keep[0] = 1;
		keep[p.size() - 1] = 1;
		if (closed && p.size() > 3) {
			keep[p.size() / 2] = 1;
			dp(p, 0, p.size() / 2, tol2, keep);
			dp(p, p.size() / 2, p.size() - 1, tol2, keep);
		} else {
			dp(p, 0, p.size() - 1, tol2, keep);
		}
		std::vector<P> q;
		for (size_t i = 0; i < p.size(); i++) {
			if (keep[i]) {
				q.push_back(p[i]);
			}
		}
		const size_t n = q.size();
		if (n < 2) {
			return;
		}
		for (size_t i = 0; i < n; i++) {
			ln.xy.push_back(q[i].x);
			ln.xy.push_back(q[i].y);
		}
		lines_.push_back(std::move(ln));
		if (!draw) {
			return;
		}
		// normal da esquerda por ponto (média dos trechos vizinhos, com o canto em esquadro limitado)
		auto seg_n = [&](size_t a, size_t b) {
			double dx = q[b].x - q[a].x, dy = q[b].y - q[a].y;
			const double l = std::sqrt(dx * dx + dy * dy);
			if (l < 1e-9) {
				return P{ 0.0, 0.0 };
			}
			// esquerda de quem anda na direção d, com y para baixo: (dy, -dx)
			return P{ dy / l, -dx / l };
		};
		const int64_t base = verts.size();
		for (size_t i = 0; i < n; i++) {
			P n1{ 0, 0 }, n2{ 0, 0 };
			bool has1 = false, has2 = false;
			if (i > 0) {
				n1 = seg_n(i - 1, i);
				has1 = true;
			} else if (closed) {
				n1 = seg_n(n - 1, 0);
				has1 = true;
			}
			if (i + 1 < n) {
				n2 = seg_n(i, i + 1);
				has2 = true;
			} else if (closed) {
				n2 = seg_n(n - 1, 0);
				has2 = true;
			}
			// ponta de linha aberta: a direção vem de 1,5 px para dentro (o último trecho, do canto do pixel ao
			// primeiro ponto médio, é um degrau reto e deixava a ponta torta)
			if (!closed && (i == 0 || i == n - 1)) {
				size_t j = i;
				while (true) {
					j = i == 0 ? j + 1 : j - 1;
					const double ex = q[j].x - q[i].x, ey = q[j].y - q[i].y;
					if (ex * ex + ey * ey >= 2.25 || j == 0 || j == n - 1) {
						break;
					}
				}
				if (i == 0) {
					n2 = seg_n(0, j);
				} else {
					n1 = seg_n(j, n - 1);
				}
			}
			P m;
			if (has1 && has2) {
				m = { n1.x + n2.x, n1.y + n2.y };
				double l = std::sqrt(m.x * m.x + m.y * m.y);
				if (l < 1e-9) {
					m = n2;
				} else {
					m.x /= l;
					m.y /= l;
					double c = m.x * n2.x + m.y * n2.y;
					c = c < 0.5 ? 0.5 : c;
					m.x /= c;
					m.y /= c;
				}
			} else {
				m = has1 ? n1 : n2;
			}
			const Color col0((float)(m.x * 0.25 + 0.5), (float)(m.y * 0.25 + 0.5), 0.0f, 1.0f);
			const Color col1((float)(m.x * 0.25 + 0.5), (float)(m.y * 0.25 + 0.5), 1.0f, 1.0f);
			const Vector2 pos((float)q[i].x, (float)q[i].y);
			const Vector2 uv((float)left, (float)right);
			verts.push_back(pos);
			verts.push_back(pos);
			uvs.push_back(uv);
			uvs.push_back(uv);
			cols.push_back(col0); // lado 0 = direita
			cols.push_back(col1); // lado 1 = esquerda
		}
		const size_t segs = closed ? n : n - 1;
		for (size_t i = 0; i < segs; i++) {
			const int64_t a = base + 2 * i, b = base + 2 * ((i + 1) % n);
			idx.push_back(a);
			idx.push_back(a + 1);
			idx.push_back(b + 1);
			idx.push_back(a);
			idx.push_back(b + 1);
			idx.push_back(b);
		}
		nlines++;
		npoints += n;
	};

	std::vector<int> fwd, bwd;
	// cada aresta ainda não usada começa uma linha
	for (int pass = 0; pass < 2; pass++) {
		for (int y = 0; y < h + 1; y++) {
			for (int x = 0; x < w + 1; x++) {
				// pass 0: arestas verticais (canto (x, y) saindo para baixo); pass 1: horizontais (para a direita)
				const int k = pass == 0 ? 1 : 3;
				if (!has_edge(g, x, y, k) || done_of(x, y, k)) {
					continue;
				}
				int left, right;
				if (k == 1) { // descendo pela coluna x: esquerda = pixel da direita (x, y)
					left = g.id(x, y);
					right = g.id(x - 1, y);
				} else { // indo para a direita na linha y: esquerda = pixel de cima (x, y-1)
					left = g.id(x, y - 1);
					right = g.id(x, y);
				}
				const bool sl = sea_of(left), sr = sea_of(right);
				fwd.clear();
				bwd.clear();
				bool closed = false;
				walk(x, y, k, x, y, fwd, closed);
				if (!closed) {
					// volta pelo outro lado do canto inicial (os cantos saem do fim para o começo)
					const int bk = next_edge(x, y, k);
					if (bk >= 0 && !done_of(x, y, bk)) {
						bool c2 = false;
						walk(x, y, bk, x, y, bwd, c2);
					}
				}
				std::vector<int> cs;
				cs.reserve(fwd.size() + bwd.size() + 2);
				for (size_t i = bwd.size(); i >= 2; i -= 2) {
					cs.push_back(bwd[i - 2]);
					cs.push_back(bwd[i - 1]);
				}
				cs.push_back(x);
				cs.push_back(y);
				cs.insert(cs.end(), fwd.begin(), fwd.end());
				if (closed) {
					cs.pop_back(); // o canto inicial repetido no fim
					cs.pop_back();
				}
				emit(cs, closed, left, right, sl == sr); // costa: só para as faixas (a borda é a da água)
			}
		}
	}
	out["vertices"] = verts;
	out["uvs"] = uvs;
	out["colors"] = cols;
	out["indices"] = idx;
	out["lines"] = nlines;
	out["points"] = npoints;
	return out;
}

Dictionary ImBorders::bands(const PackedInt32Array &owners, float width) {
	Dictionary out;
	const int32_t *own = owners.ptr();
	const int64_t nown = owners.size();
	auto owner_of = [&](int pid) { return pid >= 0 && pid < nown ? own[pid] : 0; };

	// meias-divisas: a divisa percorrida com o país à esquerda (rev = de trás para a frente)
	struct Half {
		int line;
		bool rev;
		int owner;
		int pid;
	};
	std::vector<Half> hs;
	for (int i = 0; i < (int)lines_.size(); i++) {
		const Line &l = lines_[i];
		const int ol = owner_of(l.left), orr = owner_of(l.right);
		if (ol == orr) {
			continue;
		}
		if (ol > 0) {
			hs.push_back({ i, false, ol, l.left });
		}
		if (orr > 0) {
			hs.push_back({ i, true, orr, l.right });
		}
	}
	auto key = [](int64_t x, int64_t y, int owner) { return ((x * 1048576 + y) << 20) ^ (int64_t)owner; };
	// meias-divisas abertas por (canto de saída, país)
	std::vector<std::pair<int64_t, int>> starts;
	starts.reserve(hs.size());
	for (int i = 0; i < (int)hs.size(); i++) {
		const Line &l = lines_[hs[i].line];
		if (l.closed) {
			continue;
		}
		const int64_t x = hs[i].rev ? l.ex : l.sx, y = hs[i].rev ? l.ey : l.sy;
		starts.push_back({ key(x, y, hs[i].owner), i });
	}
	std::sort(starts.begin(), starts.end());
	std::vector<uint8_t> used(hs.size(), 0);
	auto next_of = [&](int64_t k) -> int {
		auto it = std::lower_bound(starts.begin(), starts.end(), std::make_pair(k, -1));
		for (; it != starts.end() && it->first == k; ++it) {
			if (!used[it->second]) {
				return it->second;
			}
		}
		return -1;
	};
	auto append = [&](const Half &h, std::vector<P> &pts) {
		const std::vector<double> &xy = lines_[h.line].xy;
		const size_t n = xy.size() / 2;
		for (size_t j = 0; j < n; j++) {
			const size_t i = h.rev ? n - 1 - j : j;
			const P p{ xy[2 * i], xy[2 * i + 1] };
			if (!pts.empty() && std::abs(pts.back().x - p.x) < 1e-6 && std::abs(pts.back().y - p.y) < 1e-6) {
				continue;
			}
			pts.push_back(p);
		}
	};

	PackedVector2Array verts, uvs;
	PackedColorArray cols;
	PackedInt32Array idx;
	// meias-divisas abertas por (canto de chegada, país): para voltar ao começo da cadeia
	std::vector<std::pair<int64_t, int>> ends;
	ends.reserve(hs.size());
	for (int i = 0; i < (int)hs.size(); i++) {
		const Line &l = lines_[hs[i].line];
		if (l.closed) {
			continue;
		}
		const int64_t x = hs[i].rev ? l.sx : l.ex, y = hs[i].rev ? l.sy : l.ey;
		ends.push_back({ key(x, y, hs[i].owner), i });
	}
	std::sort(ends.begin(), ends.end());
	auto prev_of = [&](int64_t k) -> int {
		auto it = std::lower_bound(ends.begin(), ends.end(), std::make_pair(k, -1));
		for (; it != ends.end() && it->first == k; ++it) {
			if (!used[it->second]) {
				return it->second;
			}
		}
		return -1;
	};
	std::vector<P> pts;
	for (int s0 = 0; s0 < (int)hs.size(); s0++) {
		if (used[s0]) {
			continue;
		}
		// volta até o começo da cadeia (num contorno fechado para no próprio s0)
		int s = s0;
		if (!lines_[hs[s0].line].closed) {
			for (int guard = 0; guard < 100000; guard++) {
				const Line &l = lines_[hs[s].line];
				const int64_t bx = hs[s].rev ? l.ex : l.sx, by = hs[s].rev ? l.ey : l.sy;
				const int pv = prev_of(key(bx, by, hs[s].owner));
				if (pv < 0 || pv == s0) {
					break;
				}
				s = pv;
			}
		}
		used[s] = 1;
		pts.clear();
		append(hs[s], pts);
		bool closed = lines_[hs[s].line].closed;
		if (!closed) {
			// segue em frente pelas junções enquanto houver divisa do mesmo país saindo dali
			const Line &l0 = lines_[hs[s].line];
			const int64_t sx = hs[s].rev ? l0.ex : l0.sx, sy = hs[s].rev ? l0.ey : l0.sy;
			int cur = s;
			while (true) {
				const Line &l = lines_[hs[cur].line];
				const int64_t ex = hs[cur].rev ? l.sx : l.ex, ey = hs[cur].rev ? l.sy : l.ey;
				if (ex == sx && ey == sy) {
					closed = true;
					break;
				}
				const int nx = next_of(key(ex, ey, hs[s].owner));
				if (nx < 0) {
					break;
				}
				used[nx] = 1;
				append(hs[nx], pts);
				cur = nx;
			}
		}
		if (closed && pts.size() > 2 && std::abs(pts.front().x - pts.back().x) < 1e-6 &&
				std::abs(pts.front().y - pts.back().y) < 1e-6) {
			pts.pop_back();
		}
		const size_t n = pts.size();
		if (n < 2) {
			continue;
		}
		auto seg_n = [&](size_t a, size_t b) {
			const double dx = pts[b].x - pts[a].x, dy = pts[b].y - pts[a].y;
			const double l = std::sqrt(dx * dx + dy * dy);
			if (l < 1e-9) {
				return P{ 0.0, 0.0 };
			}
			return P{ dy / l, -dx / l };
		};
		const int64_t base = verts.size();
		const float pid = (float)hs[s].pid;
		for (size_t i = 0; i < n; i++) {
			P n1{ 0, 0 }, n2{ 0, 0 };
			bool h1 = false, h2 = false;
			if (i > 0 || closed) {
				n1 = seg_n(i > 0 ? i - 1 : n - 1, i);
				h1 = true;
			}
			if (i + 1 < n || closed) {
				n2 = seg_n(i, i + 1 < n ? i + 1 : 0);
				h2 = true;
			}
			P m = h1 ? n1 : n2;
			if (h1 && h2) {
				m = { n1.x + n2.x, n1.y + n2.y };
				const double l = std::sqrt(m.x * m.x + m.y * m.y);
				if (l < 1e-9) {
					m = n2;
				} else {
					m.x /= l;
					m.y /= l;
					double c = m.x * n2.x + m.y * n2.y;
					c = c < 0.35 ? 0.35 : c;
					m.x /= c;
					m.y /= c;
				}
			}
			const Vector2 p((float)pts[i].x, (float)pts[i].y);
			verts.push_back(p);
			verts.push_back(p + Vector2((float)m.x, (float)m.y) * width);
			uvs.push_back(Vector2(pid, 0.0f));
			uvs.push_back(Vector2(pid, width));
			// normal para dentro (com o canto em esquadro) ÷ 8 em 0..1: o shader pode alargar a fita de longe
			const Color nc((float)(m.x * 0.125 + 0.5), (float)(m.y * 0.125 + 0.5), 0.0f, 1.0f);
			cols.push_back(nc);
			cols.push_back(nc);
		}
		const size_t segs = closed ? n : n - 1;
		for (size_t i = 0; i < segs; i++) {
			const int64_t a = base + 2 * i, b = base + 2 * ((i + 1) % n);
			idx.push_back(a);
			idx.push_back(a + 1);
			idx.push_back(b + 1);
			idx.push_back(a);
			idx.push_back(b + 1);
			idx.push_back(b);
		}
	}
	out["vertices"] = verts;
	out["uvs"] = uvs;
	out["colors"] = cols;
	out["indices"] = idx;
	return out;
}
