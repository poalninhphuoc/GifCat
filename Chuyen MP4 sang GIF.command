#!/bin/bash
# Bấm đúp file này để chuyển mp4 -> gif
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
cd "$(dirname "$0")"
chmod +x mp42gif.sh
./mp42gif.sh
echo
echo "Xong. Nhấn phím bất kỳ để đóng..."
read -n 1 -s
