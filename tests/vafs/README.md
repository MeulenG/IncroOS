# Test packs for the VaFS driver

This folder holds what the kernel's VaFS test (`validate_vafs` in `kernel/drivers/vafs.c`) reads at boot. Three packs end up on the test disk:

- `HELLO.PAK` is `hello-world.pack` from this folder, a real pack built by bake.
- `VAFSZST.PAK` and `VAFSRAW.PAK` are written during the build by `test_pack.c`, once compressed with zstd and once without compression.

`test_pack` is a small program that runs on your machine, not in the OS. It writes packs with bake's own libraries, so you need to have built bake first. You need that for the disk image anyway.

## Looking inside a pack

After a build, `test_pack list` prints everything in a pack, with a size and a hash for every file:

```
$ build/test_pack list tests/vafs/hello-world.pack
d /usr/
d /usr/bin/
f /usr/bin/hello-world 15960 fnv1a=0xd5bc54c7
```

That's where the numbers in the kernel test come from.

## Rebuilding hello-world.pack

You only need this when bake changes its pack format. The driver reads format version 3 and refuses anything else, so the test fails with "could not mount" if the two get out of step.

The pack comes from bake's example recipe, `External/bake/examples/recipes/hello.yaml`, and the normal way to make it is `bake build hello.yaml`. That needs bake's `cvd` daemon running as root, and `External/bake/tests/system/cases/hello-build.sh` shows the steps. The current pack was made without root, with only the last step of that build: `bakectl pack` (bake `cbb4b2a`) around an already compiled `hello-world`.

If the new pack holds a different binary, update the size and hash in `vafs_check_bake_pack` with what `test_pack list` prints.

## Why not just use packs from bake?

bake always splits files into 1MB blocks, and `hello-world` fits in one of them. So that pack never makes the driver read across a block boundary, and that's where the tricky bugs live. `test_pack` uses 8KB blocks instead, and fills the pack with a 300KB file, a directory of 400 files, a deeply nested file and a symlink. The kernel test rebuilds the same content and compares.
