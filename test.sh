#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p .build
swiftc -O Sources/{Transfer,Cards,Formats,Verification,Camera,Library,Destinations,CameraLaunch,Organization,SourceRemoval}.swift Tests/*.swift -o .build/checks
.build/checks "$@"
