
# logUtils.py
logger = system.util.getLogger("MyProject.Diagnostics")

def logInfo(message):
    logger.info(message)

def logError(message):
    logger.error(message)

def logDebug(message):
    if logger.isDebugEnabled():
        logger.debug(message)