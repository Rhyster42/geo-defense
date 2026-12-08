A tower defense game by Rhyster42.

Build command:

	odin run src -out:geo-defense

My first project using Odin, with some ai assistance.

Web build (needs Emscripten; see the top of build_web.sh):

	./build_web.sh
	python3 -m http.server -d build/web 8000

Then open http://localhost:8000.

Hosting on AWS (S3 + CloudFront, Terraform): see infra/README.md.
