libwebp 1.6.0 (BSD-3-Clause, xem COPYING-libwebp) — chỉ phần mã hoá.
`lib/libwebp_tienich.a` build sẵn cho arm64 macOS 14 bằng:

    git clone --depth 1 --branch v1.6.0 https://github.com/webmproject/libwebp.git
    cd libwebp
    for f in src/enc/*.c src/dsp/*.c src/utils/*.c sharpyuv/*.c; do
      xcrun clang -O2 -target arm64-apple-macosx14.0 -I. -Isrc -DWEBP_USE_THREAD -c "$f" -o "obj/$(echo $f | tr / _).o"
    done
    libtool -static -o libwebp_tienich.a obj/*.o
