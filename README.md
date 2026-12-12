A tower defense game by Rhyster42.

Build command:

	odin run src -out:geo-defense

My first project using Odin, with some ai assistance.

Web build (needs Emscripten; see the top of build_web.sh):

	./build_web.sh
	python3 -m http.server -d build/web 8000

Then open http://localhost:8000.

On phones and tablets it plays in the browser with touch: drag a node off the
NODE button onto a spot next to the base or another node (a wall joins it to
the nearest one), then tap the node to build a tower on it or remove it. Tap a
wall to buy a gate, which lets enemies through but still joins your nodes, or
the dashed gap between two nodes to wall it; a triangle walled in all round
becomes a sector, where a solar panel makes extra energy each wave. The ? button explains the rest, and the feedback button is under settings. For the whole screen without browser
bars, add it to the home screen (iPhone: Share > Add to Home Screen; Android:
menu > Add to Home screen). To test on a phone over your local network, serve with
`python3 -m http.server -d build/web 8000 --bind 0.0.0.0` and open
http://<your computer's IP>:8000.

Hosting on AWS (S3 + CloudFront, Terraform): see infra/README.md.
