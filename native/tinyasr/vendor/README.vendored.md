# TinyASR, vendored

Telegram's TinyASR and tinylid, unmodified, from
<https://github.com/dkaraush/tinyasr> at commit
`82df8aaa266baacd80f54f80459028dd24e55b31` (Apache-2.0, see `LICENSE`).

Only `src/`, `include/`, `Cargo.toml` and `LICENSE` are copied. The upstream
repository also carries every model file in its history, well over a gigabyte,
which is why it is not a submodule.

Do not edit anything here. To move to another commit, run
`native/tinyasr/vendor.sh <commit>`; `native/tinyasr/vendor.sh --check`
compares this copy with the commit named above.
