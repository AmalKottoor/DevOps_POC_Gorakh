#Project[CupFilling_MxD]    
def print_error_log(Logger_Name,value):
	logger = system.util.getLogger(Logger_Name)
	output = "ErrorLog Data type: "+ str(type(value)) + " -- " + str(value)
	logger.infof(output)
	
	
def dset(param1,parm_header_list,parm_Status_value):
	Mem_0= ["Status"]
	parm_header_list.extend(Mem_0)
	mem_ds = system.dataset.filterColumns(param1,parm_header_list) # ["Workorder ID","Status"])
	row_count = mem_ds.getRowCount()
	for x in range(row_count):
		St = mem_ds.getValueAt(x, 1)
		if St== parm_Status_value: # Inprocess
			return str(mem_ds.getValueAt(x, 0))
			break;
		else:
			continue;


#-----------------------
#Auto start sequence 

#ds = system.tag.readBlocking('[Tulip_Test]TableData')[0].value
#print ds
#print "header",system.dataset.getColumnHeaders(ds)
##filter_ds = system.dataset.filterColumns(x, ['Status'])
##print filter_ds
##py = system.dataset.toPyDataSet(filter_ds)
#
##found = False
#target = "Inprocess"
#
#colName = "Workorder ID"
#colName_0 = "Status"
#target = "Inprocess"
#
#colIdx_0 = ds.getColumnIndex(colName_0)  # safer than hardcoding 0/1
#colIdx = ds.getColumnIndex(colName)  # safer than hardcoding 0/1
#
#found = False
#for r in range(ds.getRowCount()):
#    val = ds.getValueAt(r, colIdx_0)
#    if val == target:
#        print "row_index_num",r finding row number ,based on status value which is Inprogress
#        found = True
#        break
#
#if not found:
#    print "not found"
    
#------------------------------    

def simulationLogic(parm_id,path): # def simulationLogic(parm_id,path,reset_bit):
	
	import time
	import random
	reset_bit =system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/Sequence_Reset"])[0].value
	
	
	
	WOData = system.tag.readBlocking(["[Tulip_Test]TableData"])[0].value
	WOCount = WOData.getRowCount()
	#print WOCount
	WOID = WOData.getValueAt(0,0)
	#print WOID
	
	system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/TotalWO"], [WOCount])
	system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/Operation/Idle"], [False])

#clear stored values in Tulip output dataset 
	reset_ds = system.tag.readBlocking("[Tulip_Test]To_Tulip_Updation")[0].value
	empty = system.dataset.clearDataset(reset_ds)
	system.tag.writeBlocking("[Tulip_Test]To_Tulip_Updation", empty)
	
	
	# Read total work orders
	totalWO = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/TotalWO"])[0].value
	#Done , WorkinProgress,Planned, OnHold (Resume State)
	#
	system.perspective.closePopup('')
	
	for wo in range(0, totalWO):
		reset_bit =system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/Sequence_Reset"])[0].value
		Present_Status = str(WOData.getValueAt(wo,"Status"))
		if reset_bit == True:
			break;
		elif (Present_Status) != "Done " :
			current_work_order = WOData.getValueAt(wo,"Workorder ID")
			print wo
			print totalWO
			if (totalWO - wo) != 1:
				next_work_order = WOData.getValueAt(wo+1,"Workorder ID")
		#		print next_work_order
				system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/WorkOrderNext"], [next_work_order])
		#	else:
		#		system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/WorkOrderNext"], [""])
			system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/WorkOrder"], [current_work_order])
			Target_work_order_Qty = WOData.getValueAt(wo,"Target Qty")
			system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/TargetQty"], [Target_work_order_Qty])
		#	print Target_work_order_Qty
			operator_id = WOData.getValueAt(wo,"Operator ID")
		#	print operator_id
			system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/operatorid"], [operator_id])
			shift = WOData.getValueAt(wo,"Shift")
		#	print shift
			system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Shift"], [shift])
			WOData = system.tag.readBlocking(["[Tulip_Test]TableData"])[0].value
			newData = system.dataset.updateRow(WOData, wo, {"Status": "Inprocess"})
			system.tag.writeBlocking(["[Tulip_Test]TableData"], [newData])
			# print "🔄 Starting Work Order:", work_order
			
			# Reset KPI counters
			system.tag.writeBlocking([
			    "[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty",
			    "[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty",
			    "[MxD_Cupfiller]VirtualMachine/KPIs/Downtime",
			    "[MxD_Cupfiller]VirtualMachine/KPIs/Runtime",
			    "[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty"
			], [0, 0, 0, 0 ,0])
				
				# Setup duration logic
			if wo == 0:
			    system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/SetupDuration"], [5])
			    setup_duration = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/SetupDuration"])[0].value
			    
			else:
			    setup = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/SetupDuration"])[0].value
			    system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/SetupDuration"], [max(setup - 1, 0)])
			    setup_duration = 0 # Force the value to zero for rest of the wo  
			    
			if (totalWO - wo) == 1:
				system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/WorkOrderNext"], [""])
			# Read TotalQty and StandardRate
			TotalQty = Target_work_order_Qty
			#system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty"])[0].value
			StandardRate = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/StandardRate"])[0].value
			
			# Generate defect positions
			defect_count = int(round(0.1 * TotalQty))
			defect_indices = random.sample(range(TotalQty), defect_count)
			
			halfway_point = TotalQty // 2
			downtime_triggered = False
			
			time.sleep(StandardRate)
			start = system.date.now()
			system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/StartDate"], [start])
			
			produced = 0
			downtime_total = 0
			RuntimeCalc = 0
			system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Runtime"], [0])
			print " outside While Target_work_order_Qty:",Target_work_order_Qty , "TotalQty:",TotalQty , "produced:",produced
			while produced < TotalQty:
			    # Trigger randomized downtime if halfway and at least 15
			    reset_bit =system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/Sequence_Reset"])[0].value
			    print (" Inside  While Target_work_order_Qty:",Target_work_order_Qty , "TotalQty:",TotalQty , "produced:",produced)
			    system.perspective.print(" Inside  While Target_work_order_Qty:" + str(Target_work_order_Qty) +  "TotalQty:"+ str(TotalQty) + "produced:" +str(produced))
#				logger = system.util.getLogger("While Loop ")
#				logger.infof(" Inside  While Target_work_order_Qty:" + Target_work_order_Qty +  "TotalQty:"+ TotalQty + "produced:" +produced)
			 #   system.print( " Inside  While Target_work_order_Qty:",Target_work_order_Qty , "TotalQty:",TotalQty , "produced:",produced)
			    if reset_bit == True : 
			    	break;
			    else: 
				    if not downtime_triggered and produced == halfway_point and halfway_point >= 15:
				        random_downtime = random.randint(15, 30)  # secs
				        print "⏸️ Triggering downtime:", random_downtime, "seconds"
				        down_start = system.date.now()
				        system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/Operation/Down"], [True])
				        system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Downtime"], [random_downtime])
				        time.sleep(random_downtime)
				        system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/Operation/Down"], [False])
				        down_end = system.date.now()
				        downtime = system.date.secondsBetween(down_start, down_end)
				        downtime_total += downtime
				        #system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Downtime"], [downtime])
				        # print "✔️ Downtime complete:", downtime, "seconds"
				        downtime_triggered = True
				
				    time.sleep(StandardRate)
				
				    if produced in defect_indices:
						dq = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value
						system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"], [dq + 1])
						print "update defect pcs "
						d1 = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value
						g1 = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty"])[0].value
						tt = g1 +d1  
						print "update Total pcs "
						system.tag.writeBlocking("[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty",[tt])
				    else:
						gq = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty"])[0].value
						system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty"], [gq + 1])
						print "update Good pcs "
						d1 = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value
						g1 = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty"])[0].value
						tt = g1 +d1  
						print "update Total pcs "
						system.tag.writeBlocking("[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty",[tt])
						
				    RuntimeCalc = RuntimeCalc + StandardRate
				    system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Runtime"], [RuntimeCalc])
				    produced += 1
			end = system.date.now()
			runtime = system.date.secondsBetween(start, end)
			system.tag.writeBlocking([
			    "[MxD_Cupfiller]VirtualMachine/KPIs/EndDate",
			    "[MxD_Cupfiller]VirtualMachine/KPIs/Runtime" 		    
			], [end, runtime])
			
			# Write defect reason only if DefectQty > 0
			defect_qty = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value
			if reset_bit == True : 
			   	break;
			else:
				if defect_qty > 0:
				    reason = "Underfilled" if wo % 2 == 1 else "Overfilled"
				    system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectReason"], [reason])
				
				if wo == (totalWO -1):
					system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/LineClearanceDuration"], [5])
					system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/WorkOrderNext"], [""])	
			
				
			WOData 			= system.tag.readBlocking(["[Tulip_Test]TableData"])[0].value
			qty_scrap 		= system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value
			good_quantity 	= system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty"])[0].value
			qty_complete 	= system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty"])[0].value
			#good_quantity + qty_scrap
			
			#setup_duration = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/SetupDuration"])[0].value
			actual_work_orderduration 	= system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Runtime"])[0].value
			downtimeduration 			= system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Downtime"])[0].value
			oee 			= system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/OEE"])[0].value
			availability 	= (system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Availability"])[0].value)
			performance 	= system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Performance"])[0].value
			quality 		= system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Quality"])[0].value
			#system.tag.writeBlocking("[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty",[tt]) # new added 
			if reset_bit == True : 
			   	break;
			else:	
				print " Outisde While IF loop Target_work_order_Qty:",Target_work_order_Qty , "TotalQty:",TotalQty , "produced:",produced
				if wo == (totalWO-1):
					line_clearanceduration 	= system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/LineClearanceDuration"])[0].value
					newData 		= system.dataset.updateRow(WOData, wo, {"Status": "Done","Defect Qty": qty_scrap,"Good Qty":good_quantity,"Total Qty":qty_complete,"Setup Duration":setup_duration,"LineClearance Duration":line_clearanceduration,"Workorder Duration":actual_work_orderduration,"Downtime(Sec.)":downtimeduration,"OEE(%)":oee,"Availability(%)":availability,"Performance(%)":performance,"Quality(%)":quality})
					system.tag.writeBlocking(["[Tulip_Test]TableData"], [newData])
					system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/TotalWO"], [totalWO - wo])
					RuntimeCalc = 0
					
# update new row to tulip dataset revised on 2026-Jan-01
					inpu_ds = system.tag.readBlocking("[Tulip_Test]TableData")[0].value
					rf_index = wo
					cols = system.dataset.getColumnHeaders(inpu_ds)
					row_data = {}
					for col in cols:
						row_data[col] = inpu_ds.getValueAt(rf_index, col)
	
					update_ds = system.dataset.clearDataset(system.tag.readBlocking("[Tulip_Test]To_Tulip_Updation")[0].value) # empty the dataset with column name 
					cols = system.dataset.getColumnHeaders(update_ds)  # ordered list of column names
					newItem = row_data # {"Status": 'Inprogres','number':0}  # your key/value source
					newRow = [newItem.get(col, None) for col in cols]
					newDs = system.dataset.addRow(update_ds, newRow)
					system.tag.writeBlocking("[Tulip_Test]To_Tulip_Updation", [newDs])
				else:
					line_clearanceduration = 0
					newData 		= system.dataset.updateRow(WOData, wo, {"Status": "Done","Defect Qty": qty_scrap,"Good Qty":good_quantity,"Total Qty":qty_complete,"Setup Duration":setup_duration,"LineClearance Duration":line_clearanceduration,"Workorder Duration":actual_work_orderduration,"Downtime(Sec.)":downtimeduration,"OEE(%)":oee,"Availability(%)":availability,"Performance(%)":performance,"Quality(%)":quality})
					system.tag.writeBlocking(["[Tulip_Test]TableData"], [newData])
					system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/TotalWO"], [totalWO - wo])
					RuntimeCalc = 0
					
# update new row to tulip dataset revised on 2026-Jan-01
					inpu_ds = system.tag.readBlocking("[Tulip_Test]TableData")[0].value
					rf_index = wo
					cols = system.dataset.getColumnHeaders(inpu_ds)
					row_data = {}
					for col in cols:
						row_data[col] = inpu_ds.getValueAt(rf_index, col)
	
					update_ds = system.dataset.clearDataset(system.tag.readBlocking("[Tulip_Test]To_Tulip_Updation")[0].value) # empty the dataset with column name 
					cols = system.dataset.getColumnHeaders(update_ds)  # ordered list of column names
					newItem = row_data # {"Status": 'Inprogres','number':0}  # your key/value source
					newRow = [newItem.get(col, None) for col in cols]
					newDs = system.dataset.addRow(update_ds, newRow)
					system.tag.writeBlocking("[Tulip_Test]To_Tulip_Updation", [newDs])
					
					
#			# Adjust WO count
			
		elif (Present_Status) == "Done" :
			continue;
		else:
			system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/Operation/Idle"], [True]) 
			break;
	if reset_bit != True :
		system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/Operation/Idle"], [True]) 
		id_1 = parm_id
		view = path
		system.perspective.openPopup(id_1, view)
		messageType  = 'Button Disbale'
		payload = {'Enable': True}
		system.perspective.sendMessage(messageType, payload)
	