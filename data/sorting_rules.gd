extends RefCounted

## G07 首区分拣：两源各至两仓，每线一包；接收仓实存与在途预约共用容量。
const Automation := preload("res://data/automation_rules.gd")
const MATERIALS := preload("res://data/industry_rules.gd").MATERIALS
const SOURCES := ["normal", "wet"]
const DEPOTS := 2
const PACKET := Automation.PACKET
const CAPACITY := PACKET * 2
const KEEP := preload("res://core/recycling.gd").OUTPUT_LIMIT
const MAX_PRIORITY := 4
