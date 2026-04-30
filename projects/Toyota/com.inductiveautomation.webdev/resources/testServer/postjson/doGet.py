def doGet(request, session):
	# Accept JSON data from a POST request.
# Expecting 'names' and 'values' lists of equal length.

	data = request['data']
	names = data['names']
	values = data['values']
	
	system.util.getLogger("WebDev").infof("Names: %s | Values: %s", names, values)
	
	html = "<html><body>"
	for i in range(len(names)):
	    html += "%s: %s<br>" % (names[i], values[i])
	html += "</body></html>"
	
	return {'html': html}