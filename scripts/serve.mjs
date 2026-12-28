#!/usr/bin/env node
// Minimal static dev server for the exported web build (no dependencies).
// Usage: node scripts/serve.mjs [port] [rootDir] [--host 0.0.0.0]
import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..");

const MIME = {
	".html": "text/html; charset=utf-8",
	".htm": "text/html; charset=utf-8",
	".js": "text/javascript; charset=utf-8",
	".mjs": "text/javascript; charset=utf-8",
	".wasm": "application/wasm",
	".json": "application/json; charset=utf-8",
	".webmanifest": "application/manifest+json",
	".png": "image/png",
	".svg": "image/svg+xml",
	".css": "text/css; charset=utf-8",
	".pck": "application/octet-stream",
	".ico": "image/x-icon",
	".txt": "text/plain; charset=utf-8",
	".map": "application/json"
};

function parseArgs(argv) {
	let port = 8060;
	let root = path.join(projectRoot, "build", "web");
	let host = "127.0.0.1";
	const positional = [];
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		if (a === "--host" && i + 1 < argv.length) {
			host = argv[++i];
		} else if (a === "--port" && i + 1 < argv.length) {
			port = Number(argv[++i]);
		} else {
			positional.push(a);
		}
	}
	if (positional.length > 0) port = Number(positional[0]) || port;
	if (positional.length > 1) root = path.resolve(positional[1]);
	return { port, root, host };
}

const { port, root, host } = parseArgs(process.argv.slice(2));
if (!fs.existsSync(root)) {
	console.error(`[serve] root directory not found: ${root}`);
	process.exit(1);
}

const server = http.createServer((req, res) => {
	try {
		const urlPath = decodeURIComponent((req.url || "/").split("?")[0]);
		let rel = urlPath.replace(/^\/+/, "");
		if (rel === "") rel = "index.html";
		const abs = path.resolve(root, rel);
		const rootAbs = path.resolve(root);
		if (abs !== rootAbs && !abs.startsWith(rootAbs + path.sep)) {
			res.writeHead(403, { "Content-Type": "text/plain" });
			res.end("Forbidden");
			return;
		}
		let filePath = abs;
		let stat = null;
		try {
			stat = fs.statSync(filePath);
			if (stat.isDirectory()) {
				filePath = path.join(filePath, "index.html");
				stat = fs.statSync(filePath);
			}
		} catch (err) {
			stat = null;
		}
		if (!stat) {
			res.writeHead(404, { "Content-Type": "text/plain", "Cache-Control": "no-store" });
			res.end("Not found: " + rel);
			return;
		}
		const ext = path.extname(filePath).toLowerCase();
		const type = MIME[ext] || "application/octet-stream";
		res.writeHead(200, {
			"Content-Type": type,
			"Content-Length": stat.size,
			"Cache-Control": "no-store",
			"Service-Worker-Allowed": "/"
		});
		if (req.method === "HEAD") {
			res.end();
			return;
		}
		fs.createReadStream(filePath).pipe(res);
	} catch (err) {
		res.writeHead(500, { "Content-Type": "text/plain" });
		res.end("Server error: " + String(err));
	}
});

server.listen(port, host, () => {
	console.log(`[serve] http://${host === "0.0.0.0" ? "localhost" : host}:${port}/ -> ${root}`);
});

const shutdown = () => {
	server.close(() => process.exit(0));
	setTimeout(() => process.exit(0), 500);
};
process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);
