extends RefCounted

## 只供环形地理使用。老版西水保留负 x，不经这些函数折回陆图。
const INVALID := Vector2i(-1, -1)


static func canonical(cell: Vector2i, size: Vector2i) -> Vector2i:
	if size.x <= 0 or size.y <= 0:
		return INVALID
	return Vector2i(posmod(cell.x, size.x), cell.y)


static func contains_y(y: int, height: int) -> bool:
	return y >= 0 and y < height


## 取最短有向距离，半圈等距固定向东。先分别归一化，避免直接相减溢出。
static func delta_x(from_x: int, to_x: int, width: int) -> int:
	if width <= 0:
		return 0
	var east := posmod(posmod(to_x, width) - posmod(from_x, width), width)
	return east if east <= width - east else east - width
