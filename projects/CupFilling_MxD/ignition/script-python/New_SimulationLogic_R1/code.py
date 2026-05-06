#Project[CupFilling_MxD]    


def simulationLogic(parm_id,path,TagProvider_Path,MachineID): # def simulationLogic(parm_id,path,reset_bit):
	
	import time
	import random
	_basepath = TagProvider_Path
	_configured_path = str(_basepath )+ str(MachineID) +"/" # [MxD_Cupfiller]VirtualMachine/Cupfiller_1
	
	reset_bit =system.tag.readBlocking([_configured_path + "LogicalTags/Sequence_Reset"])[0].value
	
	
	
	WOData = system.tag.readBlocking(["[Tulip_Test]TableData"])[0].value
	WOCount = WOData.getRowCount()
	#print WOCount
	WOID = WOData.getValueAt(0,0)
	#print WOID
	
	system.tag.writeBlocking([_configured_path + "KPIs/TotalWO"], [WOCount])
	system.tag.writeBlocking([_configured_path + "Operation/Idle"], [False])

#clear stored values in Tulip output dataset 
	reset_ds = system.tag.readBlocking("[Tulip_Test]To_Tulip_Updation")[0].value
	empty = system.dataset.clearDataset(reset_ds)
	system.tag.writeBlocking("[Tulip_Test]To_Tulip_Updation", empty)
	
	
	# Read total work orders
	totalWO = system.tag.readBlocking([_configured_path + "KPIs/TotalWO"])[0].value
	#Done , WorkinProgress,Planned, OnHold (Resume State)
	#
	system.perspective.closePopup('')
	
	for wo in range(0, totalWO):
		reset_bit =system.tag.readBlocking([_configured_path + "LogicalTags/Sequence_Reset"])[0].value
		Present_Status = str(WOData.getValueAt(wo,"Status"))
		if reset_bit == True:
			break;
		elif (Present_Status) != "Done " :
			current_work_order = WOData.getValueAt(wo,"Workorder ID")
			print wo
			print totalWO
			if (totalWO - wo) != 1:
				next_work_order = WOData.getValueAt(wo+1,"Workorder ID")
				system.tag.writeBlocking([_configured_path + "KPIs/WorkOrderNext"], [next_work_order])
	
			system.tag.writeBlocking([_configured_path + "KPIs/WorkOrder"], [current_work_order])
			Target_work_order_Qty = WOData.getValueAt(wo,"Target Qty")
			system.tag.writeBlocking([_configured_path + "KPIs/TargetQty"], [Target_work_order_Qty])
			operator_id = WOData.getValueAt(wo,"Operator ID")
			system.tag.writeBlocking([_configured_path + "KPIs/operatorid"], [operator_id])
			shift = WOData.getValueAt(wo,"Shift")
			system.tag.writeBlocking([_configured_path + "KPIs/Shift"], [shift])
			WOData = system.tag.readBlocking(["[Tulip_Test]TableData"])[0].value
			newData = system.dataset.updateRow(WOData, wo, {"Status": "Inprocess"})
			system.tag.writeBlocking(["[Tulip_Test]TableData"], [newData])
			
			
			# Reset KPI counters
			system.tag.writeBlocking([
			    _configured_path + "KPIs/GoodQty",
			    _configured_path + "KPIs/DefectQty",
			    _configured_path + "KPIs/Downtime",
			    _configured_path + "KPIs/Runtime",
			    _configured_path + "KPIs/TotalQty"
			], [0, 0, 0, 0 ,0])
				
				# Setup duration logic
			if wo == 0:
			    system.tag.writeBlocking([_configured_path + "LogicalTags/SetupDuration"], [5])
			    setup_duration = system.tag.readBlocking([_configured_path + "LogicalTags/SetupDuration"])[0].value
			    
			else:
			    setup = system.tag.readBlocking([_configured_path + "LogicalTags/SetupDuration"])[0].value
			    system.tag.writeBlocking([_configured_path + "LogicalTags/SetupDuration"], [max(setup - 1, 0)])
			    setup_duration = 0 # Force the value to zero for rest of the wo  
			    
			if (totalWO - wo) == 1:
				system.tag.writeBlocking([_configured_path + "KPIs/WorkOrderNext"], [""])
			# Read TotalQty and StandardRate
			
			TotalQty = system.tag.readBlocking([_configured_path + "KPIs/TotalQty"])[0].value
			StandardRate = system.tag.readBlocking([_configured_path + "KPIs/StandardRate"])[0].value
			
			# Generate defect positions
			defect_count = int(round(0.1 * Target_work_order_Qty))
			defect_indices = random.sample(range(Target_work_order_Qty), defect_count)
			
			halfway_point = Target_work_order_Qty // 2
			downtime_triggered = False
			
			time.sleep(StandardRate)
			start = system.date.now()
			system.tag.writeBlocking([_configured_path + "KPIs/StartDate"], [start])
			
			produced = 0
			downtime_total = 0
			RuntimeCalc = 0
			defect_qty = 0 
			good_qty = 0 
			system.tag.writeBlocking([_configured_path + "KPIs/Runtime"], [0])
			print " outside While Target_work_order_Qty:",Target_work_order_Qty , "TotalQty:",TotalQty , "produced:",produced
			while produced < Target_work_order_Qty:
			    # Trigger randomized downtime if halfway and at least 15
			    reset_bit =system.tag.readBlocking([_configured_path + "LogicalTags/Sequence_Reset"])[0].value
			    print (" Inside  While Target_work_order_Qty:",Target_work_order_Qty , "TotalQty:",TotalQty , "produced:",produced)
			    system.perspective.print(" Inside  While Target_work_order_Qty:" + str(Target_work_order_Qty) +  "TotalQty:"+ str(TotalQty) + "produced:" +str(produced))
			    system.perspective.print(" Inside  While Defect Count:" + str(defect_count) +  "defect_indices:"+ str(defect_indices) )

			    if reset_bit == True : 
			    	break;
			    else: 
				    if not downtime_triggered and produced == halfway_point and halfway_point >= 15:
				        random_downtime = random.randint(15, 30)  # secs
				        print "⏸️ Triggering downtime:", random_downtime, "seconds"
				        down_start = system.date.now()
				        system.tag.writeBlocking([_configured_path + "Operation/Down"], [True])
				        system.tag.writeBlocking([_configured_path + "KPIs/Downtime"], [random_downtime])
				        time.sleep(random_downtime)
				        system.tag.writeBlocking([_configured_path + "Operation/Down"], [False])
				        down_end = system.date.now()
				        downtime = system.date.secondsBetween(down_start, down_end)
				        downtime_total += downtime
				        #system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Downtime"], [downtime])
				        # print "✔️ Downtime complete:", downtime, "seconds"
				        downtime_triggered = True
				
				    time.sleep(StandardRate)
				
				    if produced in defect_indices: # due to this loop issue 
#						dq = int(system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value)
#						dq+=1
						defect_qty +=1
						system.tag.writeBlocking([_configured_path + "KPIs/DefectQty"], [defect_qty])
						print "update defect pcs "
#						d1 = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value
#						g1 = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty"])[0].value
#						tt = g1 +d1  
						system.perspective.print ("Defect Qty Indices 0:" + str(defect_qty))
#						system.tag.writeBlocking("[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty",[tt])
						
				    else: # due to this loop issue 
#						gq = int(system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty"])[0].value)
#						gq+=1
						good_qty +=1
						system.tag.writeBlocking([_configured_path + "KPIs/GoodQty"], [good_qty])
						print "update Good pcs "
#						d1 = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"])[0].value
#						g1 = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty"])[0].value
#						tt = g1 +d1  
						system.perspective.print ("Good Qty Indices 1 :" + str(good_qty) )
#						system.tag.writeBlocking("[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty",[tt])
						
				    RuntimeCalc = RuntimeCalc + StandardRate
				    system.tag.writeBlocking([_configured_path + "KPIs/Runtime"], [RuntimeCalc])
				    produced += 1
				    system.tag.writeBlocking(_configured_path + "KPIs/TotalQty",[produced])
			end = system.date.now()
			runtime = system.date.secondsBetween(start, end)
			system.tag.writeBlocking([
			   _configured_path + "KPIs/EndDate",
			    _configured_path + "KPIs/Runtime" 		    
			], [end, runtime])
			
			# Write defect reason only if DefectQty > 0
			defect_qty = system.tag.readBlocking([_configured_path + "KPIs/DefectQty"])[0].value
			if reset_bit == True : 
			   	break;
			else:
				if defect_qty > 0:
				    reason = "Underfilled" if wo % 2 == 1 else "Overfilled"
				    system.tag.writeBlocking([_configured_path + "KPIs/DefectReason"], [reason])
				
				if wo == (totalWO -1):
					system.tag.writeBlocking([_configured_path + "LogicalTags/LineClearanceDuration"], [5])
					system.tag.writeBlocking([_configured_path + "KPIs/WorkOrderNext"], [""])	
			
				
			WOData 			= system.tag.readBlocking(["[Tulip_Test]TableData"])[0].value
			qty_scrap 		= system.tag.readBlocking([_configured_path + "KPIs/DefectQty"])[0].value
			good_quantity 	= system.tag.readBlocking([_configured_path + "KPIs/GoodQty"])[0].value
			qty_complete 	= system.tag.readBlocking([_configured_path + "KPIs/TotalQty"])[0].value
			#good_quantity + qty_scrap
			
			#setup_duration = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/LogicalTags/SetupDuration"])[0].value
			actual_work_orderduration 	= system.tag.readBlocking([_configured_path + "KPIs/Runtime"])[0].value
			downtimeduration 			= system.tag.readBlocking([_configured_path + "KPIs/Downtime"])[0].value
			oee 			= system.tag.readBlocking([_configured_path + "KPIs/OEE"])[0].value
			availability 	= (system.tag.readBlocking([_configured_path + "KPIs/Availability"])[0].value)
			performance 	= system.tag.readBlocking([_configured_path + "KPIs/Performance"])[0].value
			quality 		= system.tag.readBlocking([_configured_path + "KPIs/Quality"])[0].value
			#system.tag.writeBlocking("[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty",[tt]) # new added 
			if reset_bit == True : 
			   	break;
			else:	
				print " Outisde While IF loop Target_work_order_Qty:",Target_work_order_Qty , "TotalQty:",TotalQty , "produced:",produced
				if wo == (totalWO-1):
					line_clearanceduration 	= system.tag.readBlocking([_configured_path + "LogicalTags/LineClearanceDuration"])[0].value
					newData 		= system.dataset.updateRow(WOData, wo, {"Status": "Done","Defect Qty": qty_scrap,"Good Qty":good_quantity,"Total Qty":qty_complete,"Setup Duration":setup_duration,"LineClearance Duration":line_clearanceduration,"Workorder Duration":actual_work_orderduration,"Downtime(Sec.)":downtimeduration,"OEE(%)":oee,"Availability(%)":availability,"Performance(%)":performance,"Quality(%)":quality})
					system.tag.writeBlocking(["[Tulip_Test]TableData"], [newData])
					system.tag.writeBlocking([_configured_path + "KPIs/TotalWO"], [totalWO - wo])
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
					system.tag.writeBlocking([_configured_path + "KPIs/TotalWO"], [totalWO - wo])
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
			system.tag.writeBlocking([_configured_path + "Operation/Idle"], [True]) 
			break;
	if reset_bit != True :
		system.tag.writeBlocking([_configured_path + "Operation/Idle"], [True]) 
		id_1 = parm_id
		view = path
		system.perspective.openPopup(id_1, view)
		messageType  = 'Button Disbale'
		payload = {'Enable': True}
		system.perspective.sendMessage(messageType, payload)
	