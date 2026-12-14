# ビルドとテスト

Apple Silicon Mac、macOS 14以降、Xcode Command Line Tools（SwiftコンパイラとmacOS SDK）、CMake、Python 3、Node.jsが必要です。言語モードはSwift 5です。配布ZIPを使う場合、これらの開発ツールは不要です。

以下はリポジトリのルートで実行します。依存ファイルとテスト出力はGit管理外の`.build/`へ置きます。

## 音声認識エンジンとモデル

固定コミットのwhisper.cppとsmall多言語モデルを取得し、チェックサムを検証します。ネットワーク接続はこの準備段階だけ必要です。

```sh
mkdir -p .build/native-runtime
curl -fL --retry 3 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/96ec4d9823e9d0211944172da35f9f29134af990 -o .build/native-runtime/whisper.tar.gz
echo '4d46e659151f31535b3947e322a58b0c604d3cbe93dfb284294e989a19d25ad7  .build/native-runtime/whisper.tar.gz' | shasum -a 256 -c -
tar -xzf .build/native-runtime/whisper.tar.gz -C .build/native-runtime
curl -fL --retry 3 https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin -o .build/native-runtime/ggml-small.bin
echo '1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b  .build/native-runtime/ggml-small.bin' | shasum -a 256 -c -

cmake -S .build/native-runtime/whisper.cpp-96ec4d9823e9d0211944172da35f9f29134af990 \
  -B .build/native-runtime/whisper-build-1.9.6 \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DBUILD_SHARED_LIBS=OFF \
  "-DCMAKE_C_FLAGS=-ffile-prefix-map=$PWD=." \
  "-DCMAKE_CXX_FLAGS=-ffile-prefix-map=$PWD=." \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_NATIVE=OFF \
  -DGGML_CPU_ARM_ARCH=armv8.2-a+fp16+dotprod -DGGML_OPENMP=OFF -DGGML_RPC=OFF \
  -DWHISPER_BUILD_IS_DEV=OFF -DWHISPER_BUILD_TESTS=OFF \
  -DWHISPER_BUILD_SERVER=OFF -DWHISPER_CURL=OFF
cmake --build .build/native-runtime/whisper-build-1.9.6 --target whisper-cli --parallel 4
zsh build.sh
```

`Context Bridge.app`が生成されます。`build.sh`は基本テストも実行します。配布物は`zsh package.sh`で`dist/`へ生成します。署名は開発用のad-hoc署名です。モデルや実行ファイルをGitへ追加しないでください。

アイコンの元画像は `Assets/AppIcon.png` です。`build.sh` が `build-icon.sh` を呼び、macOS標準の `sips` と `iconutil` で16〜1024ピクセルの画像を含む `AppIcon.icns` を生成し、アプリに同梱します。

## テスト

```sh
zsh test.sh
zsh test-meet.sh
```

後者はloopbackサーバーとAppKitを使用します。画面・マイクを収録しません。OS機能を制限するサンドボックス内では失敗する場合があります。

メディア試験用の素材はffmpegで生成できます。ffmpegは開発専用で、アプリには同梱しません。

```sh
mkdir -p .build/export-fixture
ffmpeg -y -f lavfi -i 'testsrc2=size=640x360:rate=30' -t 6 -c:v libx264 -pix_fmt yuv420p .build/export-fixture/video.mp4
ffmpeg -y -f lavfi -i 'sine=frequency=440:sample_rate=48000' -t 12 -ac 2 .build/export-fixture/mic.wav
ffmpeg -y -f lavfi -i 'sine=frequency=660:sample_rate=48000' -t 12 -ac 2 .build/export-fixture/system.wav
zsh test-media.sh
```

ChromeでのDOM試験は`python3 -m http.server 57414 --bind 127.0.0.1`でリポジトリを配信し、`http://127.0.0.1:57414/Tests/meet-dom-fixture.html`を開きます。終了後はサーバーをCtrl-Cで停止します。合成WebRTC映像で判定を確認するもので、実Meetの動作保証ではありません。
