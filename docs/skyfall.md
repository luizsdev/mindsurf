# Local Skyfall vision replay

Run `./scripts/skyfall.sh` from the Mindsurf checkout for a five-request synthetic check.
To use a local PNG or JPEG, pass its path and up to twelve descriptions. The engine loads once per invocation.

```sh
./scripts/skyfall.sh ~/Desktop/example.png 'Save button' 'Export button'
```

The optional MindsurfSkyfall target uses JarvisCore's CapturedFrame and prints top-left coordinates
on the resized image (long edge up to 1280 px). It prints a PNG path for each single point on your
image. The demo saves only its first prediction. Open the file to see a red ring.
The private temporary JPEG is removed on normal exit. Marked copies and compilation caches
remain locally under `.build/skyfall-cache/`. Use non-sensitive examples.

This is a proposal-only experiment. It does not start the voice assistant, capture the screen,
send input events, or contact a provider. A point can be wrong even if well formed, particularly
for missing or duplicated controls. Never treat the response as permission to click.

## Runtime

Tested with macOS 27.4 on M4 Pro and Skyfall 0.4.0. The launcher checks the signature of
`/Applications/Skyfall.app`. The helper loads its LiteRT-LM library and Core AI dispatch
backend in process. A Skyfall update may change that C API. The normal Mindsurf app has
no dependency on Skyfall.

The model is [KamilPyc's Apache-2.0 community fine-tune](https://huggingface.co/KamilPyc/gemma-4-E2B-skyfall-coreai)
v1.1 at `~/Library/Application Support/Skyfall/models/gemma-4-E2B-skyfall_coreai_4k.litertlm`.
SHA-256 checked during integration was `e843e31a6697bad728db5e8125efcf5c9b0e9a34a44e49db49f82829293d9232`.
No runtime or model is bundled. The image-first prompt and row-column order follow
[Skyfall's vision protocol](https://github.com/PycKamil/skyfall/blob/main/swift/Sources/SkyfallCore/Model.swift).
