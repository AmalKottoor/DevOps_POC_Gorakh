def doGet(request, session):
	import system
	import json
	from java.net import URLEncoder
	try:
		logger = system.util.getLogger("Tulip_WebDev")
		filter_list = [{"field": "zcdyp_machine_name", "functionType": "equal", "arg": "Cupfiller1"},{"field": "levog_status", "functionType": "equal", "arg": "Work In Progress"}]
		filter_json = json.dumps(filter_list)
		encoded_filter = URLEncoder.encode(filter_json, "UTF-8")
		url = "https://partner-cognizant.tulip.co/api/v3/tables/t8C8LAwqHQdsqvnWz/records?filters=" + encoded_filter + "&limit=100"
		client = system.net.httpClient(
			username="apikey.2_j2MbqkyrhbksTvmiK",
			password="0sPmg-DACft-hWS8Qy78h775r1wC18oBkTiAU0kRT9y",
			bypassCertValidation=True,
			timeout=15000
		)
		response = client.get(url)
		logger.info("Status Code: " + str(response.getStatusCode()))
		logger.info("Final URL: " + url)
		return {
			"json": json.loads(response.getText())
		}
	except Exception as e:
		return {
			"json": {
				"status": "ERROR",
				"message": str(e)
			}
		}