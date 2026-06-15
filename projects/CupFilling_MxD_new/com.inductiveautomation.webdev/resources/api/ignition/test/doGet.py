def doGet(request, session):
	import json
	query=request["params"]
	query=query['query']

	query_json=json.loads(query)
	Usecase=query_json["usecase"]
	filter_data=query_json['filter']

	
	
	
#	Usecase = system.tag.readBlocking(["[MxD]Usecase"])[0].value
#	filterdata = system.tag.readBlocking(["[MxD]FilterData"])[0].value
	if Usecase == 'productionorder':
		PONumber = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/ProductionOrder 1"])[0].value
		PartDetails = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/ProductDetails"])[0].value
		PartName = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/PartNumber"])[0].value
		PODateTime = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/POStartDate"])[0].value
		TargetQty = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/POTragetQty"])[0].value
		GoodParts = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/GoodParts"])[0].value
		BadParts = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/BadParts"])[0].value
		ReasonForBadParts = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/ReasonsBadParts"])[0].value
		OperatorDetails = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/Operator"])[0].value
		Stage = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/Stage"])[0].value
		POStatus = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/POStatus"])[0].value
		TotalPartsProduced = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/TotalPartsProduced"])[0].value
		PoReleaseDate = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/PODate"])[0].value
		PoActualStartDate =system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/POStartDate"])[0].value
		PoActualCompletionDate = system.tag.readBlocking(["[MxD]AFS_Simulation/OrderDetails/POEndDate"])[0].value
		assetName = "Agile Factory Simulator"
		siteName = "Chicago HQ"
		areaName = "MxD Tech Lab"
		# Create a JSON string template
		json_template = '{"usecase":"productionorder","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"poNumber","value": "%s"}, {"key":"poDateTime","value":"%s"}, {"key":"partDetails","value":"%s"}, {"key":"partName","value":"%s"}, {"key":"targetQty","value":"%s"}, {"key":"goodParts","value":"%s"}, {"key":"badParts","value":"%s"},{"key":"totalPartsProduced","value":"%s"},{"key":"reasonForBadParts","value":"%s"}, {"key":"stage","value":"%s"}, {"key":"operatorDetails","value":"%s"}, {"key":"poStatus","value":"%s"},{"key":"PoReleaseDate","value":"%s"},{"key":"PoActualStartDate","value":"%s"},{"key":"PoActualCompletionDate","value":"%s"}]}]}'
	#		return {json_template}
		# Use string formatting to insert the variables into the JSON string
		json_string = json_template % (assetName, siteName,areaName,PONumber,PODateTime,PartDetails,PartName,TargetQty,GoodParts,BadParts,TotalPartsProduced,ReasonForBadParts,Stage,OperatorDetails,POStatus,PoReleaseDate,PoActualStartDate,PoActualCompletionDate)
	#		return {htmlval}
		return {"json":json_string}
	if Usecase == 'assets':	
		json_template = '{"usecase":"assets","data":[{"1":[{"key":"assetName","value":"Agile Factory Simulator"}],{"2":[{"key":"assetName","value":"Machinery Fault Simulator"}]}}'
		return {"json":json_template}
	if Usecase == 'alarms':
		site_list=list(filter(lambda l : l['key']=='siteName',filter_data))
		asset_list=list(filter(lambda l : l['key']=='assetName',filter_data))
		site_name=site_list[0]['value']
		asset_name=asset_list[0]['value']
		HighRPM = system.tag.readBlocking("[default]RPM")
		if HighRPM[0].value >= 1000:
			Alarmval = system.tag.readBlocking("[default]RPM.value")
			Timestampval = system.tag.readBlocking("[default]RPM.Timestamp")
			Alarmpriority = system.tag.readBlocking("[default]RPM/Alarms/Alarm.Priority")
			AlarmActive = system.tag.readBlocking("[default]RPM/Alarms.HasActive")
			htmlval = "alarmName:High Vibration Alarm, assetName:Motor Fault Simulator,plantName:Chicago HQ,areaName:MxD Tech Lab,severity:"+ str(Alarmpriority[0].value)+"alarmTimestamp:"+str(Timestampval[0].value)
	#		htmlval = '{"alarmName":"High Vibration Alarm", "assetName":"Motor Fault Simulator","plantName":"Chicago HQ","areaName":"MxD Tech Lab","severity":+ str(Alarmpriority[0].value)+"alarmTimestamp":+str(Timestampval[0].value)}'
	#		htmlval = "High Vibration Alarm ,Motor Fault Simulator,Chicago HQ,MxD Tech Lab,"+ str(Alarmpriority[0].value)+" at "+str(Timestampval[0].value)
	#		return {'html': '<html><body>'+htmlval+'</body></html>'}
	#		return (system.util.jsonEncode(htmlval))
			# Define your variables
			alarmName = "High Vibration Alarm"
			assetName = "Motor Fault Simulator"
			plantName = "Chicago HQ"
			areaName = "MxD Tech Lab"
			severity = str(Alarmpriority[0].value)
			alarmTimestamp = str(Timestampval[0].value)
			alarmactive = str(AlarmActive[0].value)
			# Create a JSON string template
			json_template = '{"alarmName": "%s", "assetName": "%s", "siteName": "%s","areaName": "%s", "severity": "%s", "alarmTimestamp": "%s","alarmactive":"%s"}'
	#		return {json_template}
			# Use string formatting to insert the variables into the JSON string
			json_string = json_template % (alarmName, assetName, plantName,areaName,severity,alarmTimestamp,alarmactive)
	#		return {htmlval}
			return {"json":json_string}
		else:
			Alarmval = system.tag.readBlocking("[default]RPM.value")
			Timestampval = system.tag.readBlocking("[default]RPM.Timestamp")
			Alarmpriority = system.tag.readBlocking("[default]RPM/Alarms/Alarm.Priority")
			AlarmActive = system.tag.readBlocking("[default]RPM/Alarms.HasActive")
			htmlval = "alarmName:High Vibration Alarm, assetName:Motor Fault Simulator,plantName:Chicago HQ,areaName:MxD Tech Lab,severity:"+ str(Alarmpriority[0].value)+"alarmTimestamp:"+str(Timestampval[0].value)
	#		htmlval = '{"alarmName":"High Vibration Alarm", "assetName":"Motor Fault Simulator","plantName":"Chicago HQ","areaName":"MxD Tech Lab","severity":+ str(Alarmpriority[0].value)+"alarmTimestamp":+str(Timestampval[0].value)}'
	#		htmlval = "High Vibration Alarm ,Motor Fault Simulator,Chicago HQ,MxD Tech Lab,"+ str(Alarmpriority[0].value)+" at "+str(Timestampval[0].value)
	#		return {'html': '<html><body>'+htmlval+'</body></html>'}
	#		return (system.util.jsonEncode(htmlval))
			# Define your variables
			alarmName = "High Vibration Alarm"
			assetName = "Motor Fault Simulator"
			plantName = "Chicago HQ"
			areaName = "MxD Tech Lab"
			severity = str(Alarmpriority[0].value)
			alarmTimestamp = str(Timestampval[0].value)
			alarmactive = str(AlarmActive[0].value)
			# Create a JSON string template
			json_template = '{"alarmName": "%s", "assetName": "%s", "siteName": "%s","areaName": "%s", "severity": "%s", "alarmTimestamp": "%s","alarmactive":"%s"}'
	#		return {json_template}
			# Use string formatting to insert the variables into the JSON string
			json_string = json_template % (alarmName, assetName, plantName,areaName,severity,alarmTimestamp,alarmactive)
	#		return {htmlval}
	#		return {"json":json_string}
	#		return {'html': '<html><body>No Alarm found</body></html>'}
			return {"json":json_string}
		
	if Usecase == 'parametervalue':

		device_list=list(filter(lambda l : l['key']=='deviceName',filter_data))
		parameter_list=list(filter(lambda l : l['key']=='parameterName',filter_data))
		device_name=device_list[0]['value']
		parameter_name=parameter_list[0]['value']
		if device_name == 'motorDriveTachometer(470042)' and parameter_name=='rpm':
			RPMValue = system.tag.readBlocking(["[MxD]MFS_Offline/RPM"])[0].value
			DateTime = system.tag.readBlocking(["[MxD]MFS_Offline/RPM.Timestamp"])[0].value
			assetName = "Machinery Fault Simulator"
			siteName = "Chicago HQ"
			areaName = "MxD Tech Lab"
			# Create a JSON string template
			json_template = '{"usecase":"parametervalue","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"deviceName","value": "motorDriveTachometer(470042)"}, {"key":"RPM","value": "%s"}, {"key":"unit","value": "rpm"},{"key":"dateTime","value":"%s"}]}]}'
	#		return {json_template}
			# Use string formatting to insert the variables into the JSON string
			json_string = json_template % (assetName, siteName,areaName,RPMValue,DateTime)
	#		return {htmlval}
			return {"json":json_string}
		elif device_name == 'motorTemperature(470026)' and parameter_name=='temperature':
			RPMValue = system.tag.readBlocking(["[MxD]MFS_Offline/Temperature"])[0].value
			DateTime = system.tag.readBlocking(["[MxD]MFS_Offline/Temperature.Timestamp"])[0].value
			assetName = "Machinery Fault Simulator"
			siteName = "Chicago HQ"
			areaName = "MxD Tech Lab"
			# Create a JSON string template
			json_template = '{"usecase":"parametervalue","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"deviceName","value": "motorTemperature(470026)"},{"key":"BearingTemperature","value": "%s"},{"key":"unit","value":"Deg.C"},{"key":"dateTime","value":"%s"}]}]}'
	#		return {json_template}
			# Use string formatting to insert the variables into the JSON string
			json_string = json_template % (assetName, siteName,areaName,RPMValue,DateTime)
	#		return {htmlval}
			return {"json":json_string}
		elif device_name == 'motorCurrent(45632)' and parameter_name=='voltage':
			RPMValue = system.tag.readBlocking(["[MxD]MFS_Offline/Volt"])[0].value
			DateTime = system.tag.readBlocking(["[MxD]MFS_Offline/Volt.Timestamp"])[0].value
			assetName = "Machinery Fault Simulator"
			siteName = "Chicago HQ"
			areaName = "MxD Tech Lab"
			# Create a JSON string template
			json_template = '{"usecase":"parametervalue","data":[{"1":[{"key":"assetName","value":"%s"}, {"key":"siteName","value":"%s"}, {"key":"areaName","value": "%s"}, {"key":"deviceName","value": "motorCurrent(45632)"}, {"key":"Voltage","value": "%s"}, {"key":"unit","value":"Volts"},{"key":"dateTime","value":"%s"}]}]}'
	#		return {json_template}
			# Use string formatting to insert the variables into the JSON string
			json_string = json_template % (assetName, siteName,areaName,RPMValue,DateTime)
	#		return {htmlval}
			return {"json":json_string}
			
			