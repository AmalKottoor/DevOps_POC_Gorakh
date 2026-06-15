def simulateCupfiller1():

    import random
    import time
    print "simulation started"
    basePath = "[MxD_Cupfiller]VirtualMachine/Cupfiller_1/"
    system.tag.writeBlocking(["[MxD_Cupfiller]VirtualMachine/Cupfiller_1/LogicalTags/ResetActive"],[0])
    #newly added now
#    time.sleep(0.2)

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
    
    
    
    labelTag = basePath + "Operation/Label"
    runningTag = basePath + "MachineState/running"
    targetTag = basePath + "Operation/planned_qty"
    filledTag = basePath + "Operation/filled_count"

    target = system.tag.readBlocking([targetTag])[0].value

    if target == 0:
        print "No target qty found"
        return

    print "Simulation started. Target =", target
    mem = True
    # -----------------------------
    # LOOP UNTIL FILLED == TARGET
    # -----------------------------
    while mem:

        filled = system.tag.readBlocking([filledTag])[0].value

        # STOP CONDITION
        if filled >= target:
            print "Target reached"
            mem = False
#            break

        # -----------------------------
        # RANDOM LABEL GENERATION
        # -----------------------------
        # Bias: more "filled" to ensure completion
        labels = (
            ["filled"] * 6 +
            ["underfilled"] * 2 +
            ["overfilled"] * 1 +
            ["nocups"] * 1 +
            ["emptycups"] * 1
        )

        label = random.choice(labels)

        # WRITE TO LABEL TAG
        system.tag.writeBlocking([labelTag], [label])

        print "Label:", label, "| Filled:", filled

        # SPEED CONTROL (simulate cycle time)
        time.sleep(0.5)

    # -----------------------------
    # STOP MACHINE
    # -----------------------------
#    system.tag.writeBlocking([runningTag], [False])

    print "Simulation completed"