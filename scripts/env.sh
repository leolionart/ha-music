# SDK 27 biến @State thành macro chỉ có trong Xcode, nên máy chỉ có Command Line Tools phải dùng SDK 26.
if [[ -z "${SDKROOT:-}" && "$(xcode-select -p)" == */CommandLineTools ]]; then
  for sdk in "$(xcode-select -p)"/SDKs/MacOSX26*.sdk; do [[ -d "$sdk" ]] && SDKROOT="$sdk"; done
  [[ -n "${SDKROOT:-}" ]] || { echo "Cần Xcode hoặc MacOSX26 SDK của Command Line Tools." >&2; exit 1; }
  export SDKROOT
fi
