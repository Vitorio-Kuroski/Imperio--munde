class_name WrapAStar
extends AStar2D
## AStar2D de um mundo que dá a volta na horizontal (`MapView.wraps`): o custo de cada trecho e a
## estimativa até o destino medem pelo lado mais curto, atravessando a emenda do mapa se for mais
## perto. O motor multiplica o custo pelo weight_scale do ponto (o custo do terreno).

var width := 0.0


func _compute_cost(from_id: int, to_id: int) -> float:
	return _dist(get_point_position(from_id), get_point_position(to_id))


func _estimate_cost(from_id: int, to_id: int) -> float:
	return _dist(get_point_position(from_id), get_point_position(to_id))


func _dist(a: Vector2, b: Vector2) -> float:
	var dx := absf(a.x - b.x)
	if dx > width * 0.5:
		dx = width - dx
	var dy := a.y - b.y
	return sqrt(dx * dx + dy * dy)
