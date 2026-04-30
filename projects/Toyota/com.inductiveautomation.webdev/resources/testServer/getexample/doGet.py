def doGet(request, session):
	# Return a simple HTML response to confirm a GET request.

	html = "<html><body><h2>Hello from Ignition Web Dev!</h2></body></html>"
	return {'html': html}