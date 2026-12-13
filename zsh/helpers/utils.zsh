# Export mermaid as png
mermaid_export() {
  if ! command -v mmdc &> /dev/null; then
    echo "Command 'mmdc' not found. please install it first: https://github.com/mermaid-js/mermaid-cli?tab=readme-ov-file#installation"
    return 1
  fi

  local file="$1"
  if [ ! -f "$file" ]; then
    echo "File $file does not exist"
    return 1
  fi

  local output="$(echo "$file" | cut -f 1 -d '.').png"

  mmdc -i "$file" -o "$output" -s 6
}
