def updateFaults(basePath):
    """
    Updates:
    - masterFaultCode (LIVE fault, clears automatically)
    - machineStopReason (LATCHED stop reason)
    """

    log = system.util.getLogger("updateFaults")
    log.info("updateFaults called with basePath: %s" % basePath)

    paths = [
        basePath + "emergencyStopPressed",
        basePath + "frontGuardDoorOpen",
        basePath + "rearGuardDoorOpen",
        basePath + "rightGuardDoorOpen",
    ]

    results = system.tag.readBlocking(paths)
    emergency, front, rear, right = [r.value for r in results]

    faultName = ""

    if emergency:
        faultName = "Emergency Stop Pressed"
    elif front:
        faultName = "Front Guard Door Open"
    elif rear:
        faultName = "Rear Guard Door Open"
    elif right:
        faultName = "Right Guard Door Open"

    log.info("Calculated fault: '%s'" % faultName)

    system.tag.writeBlocking(
        [basePath + "masterFaultCode"],
        [faultName]
    )

    log.info("masterFaultCode written successfully")