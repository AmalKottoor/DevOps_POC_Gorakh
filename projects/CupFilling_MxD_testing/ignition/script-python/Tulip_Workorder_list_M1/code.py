def tulip_wo_api_call():	 # Cupfiller1 or 2 
	from java.net import URLEncoder
	import ast
	import json
	import time
	#	sequenceNumber = "" 
	# Create HTTP client with authentication
	client = system.net.httpClient(username="apikey.2_j2MbqkyrhbksTvmiK", password="0sPmg-DACft-hWS8Qy78h775r1wC18oBkTiAU0kRT9y")
	 
	# JSON filter string
	filter_json = '[{"field":"zcdyp_machine_name","functionType":"equal","arg":"Cupfiller1"},{"field":"levog_status","functionType":"equal","arg":"Work In Progress"}]' #,"field":"levog_status","functionType":"equal","arg":"Planned",{"field":"id","functionType":"equal","arg":"WO - 125"}
	 
	# URL-encode the filter string using Java's URLEncoder
	encoded_filter = URLEncoder.encode(filter_json, "UTF-8")
	 
	# Construct the full URL
	base_url = "https://partner-cognizant.tulip.co/api/v3/tables/t8C8LAwqHQdsqvnWz/records"
	url = base_url + "?filters=" + encoded_filter + '&limit=100'
	 
	# Make the GET request
	response = client.get(url)
	#	self.getSibling("Label").props.text = response.text
	data = json.loads(response.text)
	sequenceNumber = 0
	#print response.text
	headers = ["Workorder ID","Status","Machine Name","Order Type","Product Name","Start Date","End Date","Workorder Duration","shift","Setup Duration","LineClearance Duration","Workorder Duration","Downtime(Sec.)","Operator ID","Defect Qty","Good Qty","Total Qty","Target Qty","OEE(%)","Availability(%)","Performance(%)","Quality(%)"]
		
	
	# Then create an empty list, this will house our data.
	data1 = []
	data_list = data
	#print data_list
	##print data
	#sequenceNumber = ""
	for item in data_list:
	#	print item.items
	    for key, value in item.items():
	        if key == '_createdAt':
	        	createdAt = value
	#        	print createdAt       	
	        if key == '_sequenceNumber':
	        	sequenceNumber = value
	#        	print sequenceNumber
	        if key == '_updatedAt':
	        	updatedAt = value
	#        	print updatedAt
	        if key == 'acywj_timeworkorderresumed':
	        	timeworkorderresumed = value
	        if key == 'bjfrz_performance':
	        	performance = value
	        if key == 'dgvox_order_type':
	        	order_type = value
	        if key == 'djijq_operator_id':
	        	operator_id = value
	        if key == 'esgsg_line_clearanceduration':
	        	line_clearanceduration = value
	        if key == 'evsfu_downtime_end':
	        	downtime_end = value
	        if key == 'ewxux_downtime_start':
	        	downtime_start = value
	        if key == 'eyvaa_shift':
	        	shift = value
	#        	print createdAt       	
	        if key == 'eyvhj_actual_work_orderduration':
	        	actual_work_orderduration = value
	        if key == 'fcqwr_qty_scrap':
	        	qty_scrap = value
	        if key == 'flbae_product_name':
	        	product_name = value
	        if key == 'ftnlk_qty_complete':
	        	qty_complete = value
	        if key == 'gffzd_manufacture_date':
	        	manufacture_date = value
	        if key == 'id':
	        	ID = value
	        if key == 'jmwzf_program_number':
	        	program_number = value
	        if key == 'ldmuw_availability':
	        	availability = value
	        if key == 'levog_status':
	        	status = value
	        if key == 'lzwyu_order_id':
	        	order_id = value
	        if key == 'mhwba_setup_duration':
	        	setup_duration = value
	        if key == 'muwkf_customer_id':
	        	customer_id = value
	        if key == 'nmqnv_complete_date':
	        	complete_date = value
	        if key == 'odalh_notes':
	        	notes = value
	#        	print createdAt       	
	        if key == 'ortdm_good_quantity':
	        	good_quantity = value
	        if key == 'osxgx_uptime_end':
	        	uptime_end = value
	        if key == 'ovxwy_setup_clock_end':
	        	setup_clock_end = value
	        if key == 'owkvl_work_order_duration':
	        	work_order_duration = value
	        if key == 'pomnb_qty_scrap':
	        	qty_scrap = value
	        if key == 'qdbue_downtimeduration':
	        	downtimeduration = value
	        if key == 'qnnbg_target_cycle_time':
	        	target_cycle_time = value
	        if key == 'rcjpp_qty_complete':
	        	qty_complete = value
	        if key == 'reavb_qty_required':
	        	qty_required = value
	        if key == 'rmzpp_uptime_start':
	        	uptime_start = value
	        if key == 'scegz_work_order_start':
	        	work_order_start = value
	        if key == 'scnql_setup_clock_start':
	        	setup_clock_start = value
	        if key == 'ssiio_location':
	        	location = value
	        if key == 'lnadh_oee':
	        	if value != None:
	        		oee = int(value)
	        	else:
	        		oee = 0
	#        	print createdAt       	
	        if key == 'wbttt_operator':
	        	operator = value
	        if key == 'xftmo_quality':
	        	quality = value
	        if key == 'xjcvp_setupconfirmationimage':
	        	setupconfirmationimage = value
	        if key == 'yhyzQ5ENH3ygcpXzf_link_right_column':
	        	link_right_column = value
	        if key == 'zcdyp_machine_name':
	        	machine_name = value
	        if key == 'zziwa_startdate':
	        	startdate = value 
	#	    data1.append([ID,machine_name,product_name,work_order_start,order_type,status,complete_date,createdAt,sequenceNumber,updatedAt,operator_id,qty_scrap,good_quantity,qty_complete,work_order_duration,shift,setup_duration,line_clearanceduration,actual_work_orderduration,target_cycle_time,downtimeduration,oee,float(availability),float(performance),float(quality)])    	
	    data1.append([ID,status,machine_name,order_type,product_name,work_order_start,complete_date,actual_work_orderduration,shift,setup_duration,line_clearanceduration,work_order_duration,downtimeduration,operator_id,qty_scrap,good_quantity,qty_complete,qty_required,(oee),(availability),(performance),(quality)])
	TulipTable = system.dataset.toDataSet(headers, data1)
	mem_ds =  system.tag.readBlocking(["[Tulip_Test]TableData_M1"])[0].value
#print system.dataset.toPyDataSet(mem_ds)[0][1] 
#
	final_list = system.tag.readBlocking("[Tulip_Test]To_Tulip_Updation_1")[0].value

	#Updated by me for plc

	if mem_ds is None or mem_ds.getRowCount() == 0:
		#newly added now 
		if TulipTable.getRowCount()>0:
			system.tag.writeBlocking(
	            ["[Tulip_Test]TableData_M1"],
	            [TulipTable]
	        )
	        return
	
	mem_py = system.dataset.toPyDataSet(mem_ds)
	mem_wo = str(mem_py[0]["Workorder ID"])
	mem_status = str(mem_py[0]["Status"]).strip()
	
	tulip_py = system.dataset.toPyDataSet(TulipTable)
	tulip_wo = str(tulip_py[0]["Workorder ID"])
	tulip_status = str(tulip_py[0]["Status"]).strip()
	
	# --------------------------------------------------
	# READ LAST RESET MEMORY
	# --------------------------------------------------
	lastResetPath = "[MxD_Cupfiller]VirtualMachine/Cupfiller_1/LogicalTags/LastResetWO"
	lastResetWO = system.tag.readBlocking([lastResetPath])[0].value or ""
	
	# --------------------------------------------------
	# DECIDE IF RESET IS REQUIRED
	# --------------------------------------------------
	resetRequired = False
	
	# ✅ Case 1: Work Order ID changed
	if tulip_wo != mem_wo:
	    resetRequired = True
	
	# ✅ Case 2: Same WO, but status not WIP
#	elif mem_status != "Work In Progress":
	#newly added now
	elif mem_status not in ["Work In Progress", "Inprocess"]:
	    resetRequired = True
	
	# --------------------------------------------------
	# EXECUTE RESET (EDGE-GUARDED)
	# --------------------------------------------------
	if resetRequired and tulip_wo != lastResetWO:
	
	    # Write Tulip dataset first
	    if tulip_status == "Work In Progress":
	        system.tag.writeBlocking(
	            ["[Tulip_Test]TableData_M1"],
	            [TulipTable]
	        )
	
	    # ---- ACTIVATE RESET FLAG ----
	    system.tag.writeBlocking(
	        ["[MxD_Cupfiller]VirtualMachine/Cupfiller_1/LogicalTags/ResetActive"],
	        [1]
	    )
	    #newly added now
	    time.sleep(0.2)
	
	    kpiBase = "[MxD_Cupfiller]VirtualMachine/Cupfiller_1/kpi/"
	    opBase  = "[MxD_Cupfiller]VirtualMachine/Cupfiller_1/Operation/"
	
	    # ---- RESET KPI TAGS ONCE ----
	    system.tag.writeBlocking([
	        kpiBase + "runtime",
	        kpiBase + "runtime_start",
	        kpiBase + "downtime",
	        kpiBase + "downtime_start"
	    ], [0, None, 0, None])
	   
	    system.tag.writeBlocking([
		    opBase + "filled_count",
		    opBase + "underfilled_count",
		    opBase + "overfilled_count",
		    opBase + "nocup_count",
		    opBase + "emptycup_count"
		], [0,0,0,0,0])
	
	    # ---- STORE LAST RESET WO ----
	    system.tag.writeBlocking([lastResetPath], [tulip_wo])
	
	    # ---- RELEASE RESET FLAG ----
	    #newly added now
	    time.sleep(0.2)
	    system.tag.writeBlocking(
	        ["[MxD_Cupfiller]VirtualMachine/Cupfiller_1/LogicalTags/ResetActive"],
	        [0]
	    )