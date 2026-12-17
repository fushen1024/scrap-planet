extends "res://tests/test_kelp_farm_ui.gd"


func _controls() -> void:
	var ui = game._workshop.ecology.kelp
	sim.state.materials["kelp_biomass"] = 9
	_check("设置测试库存", game._save_game(false))
	game._refresh_workshop()
	await _frame()
	var before := sim.snapshot()
	await _panel(151, 135)
	_check("进入自动卖默认关闭", _active() and not ui.sale_draft.enabled and _fits())
	await _panel(246, 46)
	await _panel(159, 77)
	await _panel(241, 77)
	_check("开关、加留量和切换底价只动草稿", ui.sale_draft.enabled and ui.sale_draft.keep == 4
		and ui.sale_draft.min_price == 4 and sim.snapshot() == before and _fits())
	await _shot("sale-preview")
	await _panel(50, 135)
	_check("取消草稿不扣货", ui.sale_draft.is_empty() and sim.snapshot() == before)
	await _panel(151, 135)
	await _panel(246, 46)
	_check("落盘失败回滚全部设置", await _blocked(242) and not _farm().sale.enabled)
	await _panel(151, 135)
	await _panel(246, 46)
	await _panel(29, 77)
	await _double()
	var loaded := Simulation.new()
	_check("双触保存仅改留量，采藻机保持停机", _farm().sale.enabled and _farm().sale.keep == 2
		and _farm().stored == 9 and not _farm().enabled and ui.sale_draft.is_empty() and _fits()
		and SaveManager.load_into(loaded) and loaded.query({"kind": "kelp_farm"}).sale == _farm().sale)
	await _shot("sale-on")
	sim.advance_to(sim.state.tick + _farm().sale.next_ticks)
	game._refresh_workshop()
	await _frame()
	_check("销售后库存与余额可见", _farm().stored == 2 and game._workshop.data.coins == 48)
	await _panel(151, 135)
	await _panel(246, 46)
	await _panel(242, 135)
	_check("关闭规则不影响保护株数", not _farm().sale.enabled and _farm().keep == 6 and _fits())
