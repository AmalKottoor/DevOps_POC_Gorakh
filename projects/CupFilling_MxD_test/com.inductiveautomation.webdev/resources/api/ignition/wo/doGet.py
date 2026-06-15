def doGet(request, session):
	import json
	query=request["params"]
	query=query['query']

	query_json=json.loads(query)
	Usecase=query_json["usecase"]
	filter_data=query_json['filter']

	
	
	
#	Usecase = system.tag.readBlocking(["[MxD]Usecase"])[0].value
#	filterdata = system.tag.readBlocking(["[MxD]FilterData"])[0].value
	if Usecase == 'cupfilling_maxdefect':
		
		device_list=list(filter(lambda l : l['key']=='deviceName',filter_data))
		parameter_list=list(filter(lambda l : l['key']=='parameterName',filter_data))
		device_name=device_list[0]['value']
		parameter_name=parameter_list[0]['value']
		if device_name == 'timeline' and parameter_name=='current':
		    MaxDefect = system.tag.readBlocking("[MxD_Cupfiller]API/MaxDefect_Current")[0].value
		    WoID = system.tag.readBlocking("[MxD_Cupfiller]API/MaxDefect_WOID")[0].value
		    assetName = "Cupfilling MAchine Simulator"
		    siteName = "Chicago HQ"
		    areaName = "MxD Tech Lab"
			# Create a JSON string template
		    json_template = '{"usecase":"cupfilling_maxdefect","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"maxDefect","value": "%s"}, {"key":"work order id","value": "%s"}]}]}'
	#		return {json_template}
			# Use string formatting to insert the variables into the JSON string
		    json_string = json_template % (assetName, siteName,areaName,MaxDefect,WoID)
	#		return {htmlval}
		    return {"json":json_string}
#		MaxDefect = system.tag.readBlocking("[MxD_Cupfiller]API/MaxDefect_Current")[0].value
#		WoID = system.tag.readBlocking("[MxD_Cupfiller]API/MaxDefect_WOID")[0].value
#		
#		assetName = "Cupfilling MAchine Simulator"
#		siteName = "Chicago HQ"
#		areaName = "MxD Tech Lab"
#		
#		json_template = '{"usecase":"cupfilling_maxdefect_current","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"maxDefect","value": "%s"}, {"key":"work order id","value": "%s"}]}]}'
#	#		return {json_template}
#		# Use string formatting to insert the variables into the JSON string
#		json_string = json_template % (assetName, siteName,areaName,MaxDefect,WoID)
#	#		return {htmlval}
#		return {"json":json_string}
#	if Usecase == 'cupfilling_maxdefect_today':
#		MaxDefect = system.tag.readBlocking("[MxD_Cupfiller]API/MaxDefect_Today")[0].value
#		
#		assetName = "Cupfilling MAchine Simulator"
#		siteName = "Chicago HQ"
#		areaName = "MxD Tech Lab"
#		
#		json_template = '{"usecase":"cupfilling_maxdefect_today","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"maxDefect","value": "%s"}]}]}'
#	#		return {json_template}
#		# Use string formatting to insert the variables into the JSON string
#		json_string = json_template % (assetName, siteName,areaName,MaxDefect)
#	#		return {htmlval}
#		return {"json":json_string}
#		
#	if Usecase == 'cupfilling_maxdefect_thismonth':
#		MaxDefect = system.tag.readBlocking("[MxD_Cupfiller]API/MaxDefect_ThisMonth")[0].value
#		
#		assetName = "Cupfilling MAchine Simulator"
#		siteName = "Chicago HQ"
#		areaName = "MxD Tech Lab"
#		
#		json_template = '{"usecase":"cupfilling_maxdefect_thismonth","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"maxDefect","value": "%s"}]}]}'
#	#		return {json_template}
#		# Use string formatting to insert the variables into the JSON string
#		json_string = json_template % (assetName, siteName,areaName,MaxDefect)
#	#		return {htmlval}
#		return {"json":json_string}
#		
#	if Usecase == 'cupfilling_maxdefect_lastmonth':
#		MaxDefect = system.tag.readBlocking("[MxD_Cupfiller]API/MaxDefect_LastMonth")[0].value
#		
#		assetName = "Cupfilling MAchine Simulator"
#		siteName = "Chicago HQ"
#		areaName = "MxD Tech Lab"
#		
#		json_template = '{"usecase":"cupfilling_maxdefect","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"maxDefect","value": "%s"}]}]}'
#	#		return {json_template}
#		# Use string formatting to insert the variables into the JSON string
#		json_string = json_template % (assetName, siteName,areaName,MaxDefect)
#	#		return {htmlval}
#		return {"json":json_string}
#		
#	if Usecase == 'cupfilling_setup':
#		SetUpDuration = system.tag.readBlocking("[MxD_Cupfiller]API/SetUp_Duration")[0].value
#		SetUpOpID = system.tag.readBlocking("[MxD_Cupfiller]API/SetUp_OP_ID")[0].value
#		
#		assetName = "Cupfilling MAchine Simulator"
#		siteName = "Chicago HQ"
#		areaName = "MxD Tech Lab"
#		
#		json_template = '{"usecase":"cupfilling_maxdefect","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"setupDuration","value": "%s"}, {"key":"operator","value": "%s"}]}]}'
#	#		return {json_template}
#		# Use string formatting to insert the variables into the JSON string
#		json_string = json_template % (assetName, siteName,areaName,SetUpDuration, SetUpOpID)
#	#		return {htmlval}
#		return {"json":json_string}
			
			