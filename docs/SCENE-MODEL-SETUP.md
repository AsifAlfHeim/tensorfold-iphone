# Scene model setup

The app ships **no model weights** and downloads none. Until a model folder is in place the reader says
"Scene model not installed". Fetching it needs Asif's approval.

## The model to approve

| | |
|---|---|
| Model | [apple/coreml-stable-diffusion-v1-5-palettized](https://huggingface.co/apple/coreml-stable-diffusion-v1-5-palettized) |
| Part | `split_einsum_v2/compiled` only |
| Size | 1.57 GB |
| License | [CreativeML OpenRAIL-M](https://huggingface.co/spaces/CompVis/stable-diffusion-license): use and redistribution allowed, with use restrictions that must be passed on if the weights are ever shipped with an app |
| Contents | `TextEncoder`, `Unet`, `VAEDecoder`, `VAEEncoder`, `SafetyChecker` (`.mlmodelc`), `vocab.json`, `merges.txt` |

## Steps, after approval

1. On the Mac, with the Hugging Face CLI:

       hf download apple/coreml-stable-diffusion-v1-5-palettized \
         --include "split_einsum_v2/compiled/*" --local-dir ~/Downloads/sd15-coreml

2. Copy the `compiled` folder and name the copy `SceneModel`:

       cp -R ~/Downloads/sd15-coreml/split_einsum_v2/compiled ~/Downloads/SceneModel

3. Install a build of this branch on the device and open it once.
4. In Finder select the device, open the Files tab and drag `SceneModel` onto **TF Duo**. The result must be
   `TF Duo/SceneModel/Unet.mlmodelc` and so on, with no extra folder in between.
5. Open the reader and tap **Check again**. The empty state names any file that is still missing.

The app looks in `Documents/SceneModel`, then `Application Support/SceneModel`, then a bundled `SceneModel` resource.
Do not commit the weights to this repository.
