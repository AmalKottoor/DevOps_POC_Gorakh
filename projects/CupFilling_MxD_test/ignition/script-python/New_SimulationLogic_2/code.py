# Project[CupFilling_MxD]

def simulationLogic(parm_id, path):

    import time
    import random

    # ---------------------------------------------------------
    # Fault Messages
    # ---------------------------------------------------------
    fault_messages = [
        "Fault - Door Open",
        "Fault - Over Temp",
        "Fault(Other)",
        "Emergency Stop Pressed",
        "Rear Guard Door Open",
        "Front Guard Door Open",
        "Right Guard Door Open",
        "Machine Jam"
    ]

    # ---------------------------------------------------------
    # Read WO Table
    # ---------------------------------------------------------
    WOData = system.tag.readBlocking(
        ["[Tulip_Test]TableData"]
    )[0].value

    totalWO = WOData.getRowCount()

    system.tag.writeBlocking(
        ["[MxD_Cupfiller]VirtualMachine/KPIs/TotalWO"],
        [totalWO]
    )

    system.tag.writeBlocking(
        ["[MxD_Cupfiller]VirtualMachine/Operation/Idle"],
        [False]
    )

    system.perspective.closePopup("")

    # ---------------------------------------------------------
    # MAIN WORK ORDER LOOP
    # ---------------------------------------------------------
    for wo in range(totalWO):

        reset_bit = system.tag.readBlocking(
            ["[MxD_Cupfiller]VirtualMachine/LogicalTags/Sequence_Reset"]
        )[0].value

        if reset_bit:
            break

        Present_Status = str(WOData.getValueAt(wo, "Status"))
        if Present_Status == "Done ":
            continue

        # -----------------------------------------------------
        # WO SETUP
        # -----------------------------------------------------
        current_work_order = WOData.getValueAt(wo, "Workorder ID")
        TargetQty = int(WOData.getValueAt(wo, "Target Qty"))

        system.tag.writeBlocking([
            "[MxD_Cupfiller]VirtualMachine/KPIs/WorkOrder",
            "[MxD_Cupfiller]VirtualMachine/KPIs/TargetQty"
        ], [current_work_order, TargetQty])

        operator_id = WOData.getValueAt(wo, "Operator ID")
        shift = WOData.getValueAt(wo, "Shift")

        system.tag.writeBlocking([
            "[MxD_Cupfiller]VirtualMachine/KPIs/operatorid",
            "[MxD_Cupfiller]VirtualMachine/KPIs/Shift"
        ], [operator_id, shift])

        # Mark Inprocess
        newData = system.dataset.updateRow(
            WOData, wo, {"Status": "Inprocess"}
        )
        system.tag.writeBlocking(
            ["[Tulip_Test]TableData"],
            [newData]
        )

        # -----------------------------------------------------
        # RESET KPIs
        # -----------------------------------------------------
        system.tag.writeBlocking([
            "[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty",
            "[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty",
            "[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty",
            "[MxD_Cupfiller]VirtualMachine/KPIs/Overfilled",
            "[MxD_Cupfiller]VirtualMachine/KPIs/Underfilled",
            "[MxD_Cupfiller]VirtualMachine/KPIs/EmptyCups",
            "[MxD_Cupfiller]VirtualMachine/KPIs/NoCups",
            "[MxD_Cupfiller]VirtualMachine/KPIs/Downtime",
            "[MxD_Cupfiller]VirtualMachine/KPIs/Runtime"
        ], [0, 0, 0, 0, 0, 0, 0, 0, 0])

        system.tag.writeBlocking(
            ["[MxD_Cupfiller]VirtualMachine/KPIs/MachineStopReason"],
            ["No Fault"]
        )

        StandardRate = system.tag.readBlocking(
            ["[MxD_Cupfiller]VirtualMachine/KPIs/StandardRate"]
        )[0].value

        cup_states = (
            ["Filled"] * 6 +
            ["Overfilled"] * 2 +
            ["Underfilled"] * 1 +
            ["Empty Cups"] * 1 +
            ["No Cups"] * 1
        )
        produced = 0
        good_qty = 0
        downtime_total = 0
        RuntimeCalc = 0
        downtime_triggered = False
        halfway_point = TargetQty // 2

        start = system.date.now()
        system.tag.writeBlocking(
            ["[MxD_Cupfiller]VirtualMachine/KPIs/StartDate"],
            [start]
        )

        # -----------------------------------------------------
        # PRODUCTION LOOP
        # -----------------------------------------------------
        while good_qty < TargetQty:

            if system.tag.readBlocking(
                ["[MxD_Cupfiller]VirtualMachine/LogicalTags/Sequence_Reset"]
            )[0].value:
                break

            # ✅ Down at GoodQty / 2
            if (not downtime_triggered) and good_qty == halfway_point and halfway_point >= 1:
                downtime_triggered = True
                fault = random.choice(fault_messages)

                system.tag.writeBlocking(
                    ["[MxD_Cupfiller]VirtualMachine/KPIs/MachineStopReason"],
                    [fault]
                )

                system.tag.writeBlocking(
                    ["[MxD_Cupfiller]VirtualMachine/Operation/Down"],
                    [True]
                )

                d_start = system.date.now()
                time.sleep(random.randint(10, 30))
                d_end = system.date.now()

                system.tag.writeBlocking(
                    ["[MxD_Cupfiller]VirtualMachine/Operation/Down"],
                    [False]
                )

                downtime_total += system.date.secondsBetween(d_start, d_end)
                system.tag.writeBlocking(
                    ["[MxD_Cupfiller]VirtualMachine/KPIs/Downtime"],
                    [downtime_total]
                )

            time.sleep(StandardRate)

            cup = random.choice(cup_states)

            # ✅ Reason Code updated EVERY cycle
            system.tag.writeBlocking(
                ["[MxD_Cupfiller]VirtualMachine/KPIs/DefectReason"],
                [cup]
            )

            produced += 1
            system.tag.writeBlocking(
                ["[MxD_Cupfiller]VirtualMachine/KPIs/TotalQty"],
                [produced]
            )

            if cup == "Filled":
                good_qty += 1
                system.tag.writeBlocking(
                    ["[MxD_Cupfiller]VirtualMachine/KPIs/GoodQty"],
                    [good_qty]
                )

            elif cup == "Overfilled":
                system.tag.writeBlocking(
                    ["[MxD_Cupfiller]VirtualMachine/KPIs/Overfilled"],
                    [system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Overfilled"])[0].value + 1]
                )

            elif cup == "Underfilled":
                system.tag.writeBlocking(
                    ["[MxD_Cupfiller]VirtualMachine/KPIs/Underfilled"],
                    [system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Underfilled"])[0].value + 1]
                )

            elif cup == "Empty Cups":
                system.tag.writeBlocking(
                    ["[MxD_Cupfiller]VirtualMachine/KPIs/EmptyCups"],
                    [system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/EmptyCups"])[0].value + 1]
                )

            elif cup == "No Cups":
                system.tag.writeBlocking(
                    ["[MxD_Cupfiller]VirtualMachine/KPIs/NoCups"],
                    [system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/NoCups"])[0].value + 1]
                )

            of = system.tag.readBlocking(
                ["[MxD_Cupfiller]VirtualMachine/KPIs/Overfilled"]
            )[0].value
            uf = system.tag.readBlocking(
                ["[MxD_Cupfiller]VirtualMachine/KPIs/Underfilled"]
            )[0].value

            system.tag.writeBlocking(
                ["[MxD_Cupfiller]VirtualMachine/KPIs/DefectQty"],
                [of + uf]
            )

            RuntimeCalc += StandardRate
            system.tag.writeBlocking(
                ["[MxD_Cupfiller]VirtualMachine/KPIs/Runtime"],
                [RuntimeCalc]
            )

        # -----------------------------------------------------
        # WO COMPLETION → TABLE UPDATE
        # -----------------------------------------------------
        end = system.date.now()
        runtime = system.date.secondsBetween(start, end)

        qty_scrap = of + uf
        good_quantity = good_qty
        qty_complete = produced
        
        actual_work_orderduration = runtime
        setup_duration = system.tag.readBlocking(
	    	["[MxD_Cupfiller]VirtualMachine/LogicalTags/SetupDuration"]
		)[0].value
        
        line_clearanceduration = (
            system.tag.readBlocking(
                ["[MxD_Cupfiller]VirtualMachine/LogicalTags/LineClearanceDuration"]
            )[0].value if wo == (totalWO - 1) else 0
        )
        actual_work_orderduration = runtime
        downtimeduration = downtime_total
        oee = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/OEE"])[0].value
        availability = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Availability"])[0].value
        performance = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Performance"])[0].value
        quality = system.tag.readBlocking(["[MxD_Cupfiller]VirtualMachine/KPIs/Quality"])[0].value
        oee_fraction = oee
        
        

        WOData = system.tag.readBlocking(
            ["[Tulip_Test]TableData"]
        )[0].value

        newData = system.dataset.updateRow(
            WOData, wo,
            {
            	"Status": "Done",
            	"Defect Qty": qty_scrap,
            	"Good Qty":good_quantity,
            	"Total Qty":qty_complete,
            	"Setup Duration":setup_duration,
            	"LineClearance Duration":line_clearanceduration,
            	"Workorder Duration":actual_work_orderduration,
            	"Downtime(Sec.)":downtimeduration,
            	"OEE(%)":round(oee_fraction*100,2),
            	"Availability(%)":availability,
            	"Performance(%)":performance,
            	"Quality(%)":quality
        	}
        )

        system.tag.writeBlocking(
            ["[Tulip_Test]TableData"],
            [newData]
        )

        # -----------------------------------------------------
        # Tulip Output Dataset
        # -----------------------------------------------------
        cols = system.dataset.getColumnHeaders(newData)
        row_data = {col: newData.getValueAt(wo, col) for col in cols}

        update_ds = system.dataset.clearDataset(
            system.tag.readBlocking(
                ["[Tulip_Test]To_Tulip_Updation"]
            )[0].value
        )

        newRow = [row_data.get(col, None) for col in system.dataset.getColumnHeaders(update_ds)]
        newDs = system.dataset.addRow(update_ds, newRow)

        system.tag.writeBlocking(
            ["[Tulip_Test]To_Tulip_Updation"],
            [newDs]
        )

        system.tag.writeBlocking(
            ["[MxD_Cupfiller]VirtualMachine/LogicalTags/Sequence_Reset"],
            [1]
        )

    # ---------------------------------------------------------
    # FINAL IDLE
    # ---------------------------------------------------------
    system.tag.writeBlocking(
        ["[MxD_Cupfiller]VirtualMachine/Operation/Idle"],
        [True]
    )

    system.perspective.sendMessage(
        "Button Disbale",
        {"Enable": True}
    )