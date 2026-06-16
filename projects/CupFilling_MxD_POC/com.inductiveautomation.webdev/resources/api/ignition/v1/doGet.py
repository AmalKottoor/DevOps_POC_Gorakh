def doGet(request, session):
	import json
	
	query = request["params"]
	query = query['query']
	
	query_json = json.loads(query)
	Usecase = query_json["usecase"]
	filter_data = query_json['filter']
	
	# Common values
	siteName = "Chicago HQ"
	areaName = "MxD Tech Lab"
	assetName = "Cupfilling MAchine Simulator"
	
	
	if Usecase == 'cupfilling_maxdefect':
	    # Extract timeline value directly
	    timeline_entry = next((f for f in filter_data if f['key'] == 'timeline'), None)
	    timeline_value = timeline_entry['value'] if timeline_entry else None
	
	    if timeline_value == 'current':
	        MaxDefect = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value
	        WoID = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/WorkOrder"])[0].value
	        json_template = '{"usecase":"cupfilling_maxdefect","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"maxDefect","value": "%s"}, {"key":"work order id","value": "%s"}]}]}'
	        json_string = json_template % (assetName, siteName, areaName, MaxDefect, WoID)
	        return {"json": json_string}
	
	    elif timeline_value == 'today':
	        MaxDefect = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value
	        json_template = '{"usecase":"cupfilling_maxdefect","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"maxDefect","value": "%s"}]}]}'
	        json_string = json_template % (assetName, siteName, areaName, MaxDefect)
	        return {"json": json_string}
	
	    elif timeline_value == 'thismonth':
	        MaxDefect = system.tag.readBlocking(["[MxD_Cupfiller]API/MaxDefect_ThisMonth"])[0].value
	        json_template = '{"usecase":"cupfilling_maxdefect","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"maxDefect","value": "%s"}]}]}'
	        json_string = json_template % (assetName, siteName, areaName, MaxDefect)
	        return {"json": json_string}
	
	    elif timeline_value == 'lastmonth':
	        MaxDefect = system.tag.readBlocking(["[MxD_Cupfiller]API/MaxDefect_LastMonth"])[0].value
	        json_template = '{"usecase":"cupfilling_maxdefect","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"maxDefect","value": "%s"}]}]}'
	        json_string = json_template % (assetName, siteName, areaName, MaxDefect)
	        return {"json": json_string}
	
	elif Usecase == 'cupfilling_setup':
#	    SetUpDuration = system.tag.readBlocking(["[MxD_Cupfiller]API/SetUp_Duration"])[0].value
#	    SetUpOpID = system.tag.readBlocking(["[MxD_Cupfiller]API/SetUp_OP_ID"])[0].value
#	    LineOpID = system.tag.readBlocking(["[MxD_Cupfiller]API/Line_OP_ID"])[0].value
	    SetUpDuration = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/SetupDuration"])[0].value
	    SetUpOpID = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/operatorid"])[0].value
	    LineOpID = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/operatorid"])[0].value
	    LineDuration = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/LineClearanceDuration"])[0].value
	    remarks = system.tag.readBlocking(["[MxD_Cupfiller]API/Remarks"])[0].value
	    unit = system.tag.readBlocking("[MxD_Cupfiller]API/Line_Duration.EngUnit")[0].value
	    json_template = '{"usecase":"cupfilling_maxdefect","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"setupDuration","value": "%s"}, {"key":"setupOperator","value": "%s"}, {"key":"lineOperator","value": "%s"}, {"key":"lineDuration","value": "%s"}, {"key":"remarks","value": "%s"}, {"key":"unit","value": "%s"}]}]}'
	    json_string = json_template % (assetName, siteName, areaName, SetUpDuration, SetUpOpID, LineOpID, LineDuration, remarks,unit)
	    return {"json": json_string}