# Test packs for the VaFS driver

This folder holds what the kernel's VaFS test (`validate_vafs` in `kernel/drivers/vafs.c`) reads at boot. Three packs end up on the test disk:

- `HELLO.PAK` is `hello-world.pack` from this folder, a real pack built by bake.
- `VAFSZST.PAK` and `VAFSRAW.PAK` are written during the build by `test_pack.c`, once compressed with zstd and once without compression.

`test_pack` is a small program that runs on your machine, not in the OS. It writes packs through libvafs, the same library bake uses, so you need to have built bake first. You need that for the disk image anyway.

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

You shouldn't need to, but if you do: it was built with `bake build` from bake's own example recipe, `External/bake/examples/recipes/hello.yaml` (bake `fbed9d7`). bake needs its `cvd` daemon running for that, and `External/bake/tests/system/cases/hello-build.sh` shows the steps. If the new pack looks different, update the size and hash in `vafs_check_bake_pack` with what `test_pack list` prints.

## Why not just use packs from bake?

bake always splits files into 1MB blocks, and `hello-world` fits in one of them. So that pack never makes the driver read across a block boundary, and that's where the tricky bugs live. `test_pack` asks libvafs for 8KB blocks instead, and fills the pack with a 300KB file, a directory of 400 files, a deeply nested file and a symlink. The kernel test rebuilds the same content and compares.
