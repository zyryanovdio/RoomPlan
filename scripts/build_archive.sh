#!/bin/bash

################################################################################
# RoomPlan App - Archive Build Script
################################################################################
#
# This script builds an xcarchive for the RoomPlan app, ready for:
# - App Store submission
# - TestFlight distribution
# - Ad-hoc distribution
#
# The archive is placed in the /build directory (which is git-ignored)
#
# Usage:
#   ./scripts/build_archive.sh [configuration]
#
# Parameters:
#   configuration - Optional. Either 'Debug' or 'Release' (default: Release)
#
# Examples:
#   ./scripts/build_archive.sh              # Build Release archive
#   ./scripts/build_archive.sh Debug        # Build Debug archive
#   ./scripts/build_archive.sh Release      # Build Release archive
#
################################################################################

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
CONFIGURATION="${1:-Release}"
SCHEME="RoomPlanSimple"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${PROJECT_DIR}/build"
ARCHIVE_PATH="${BUILD_DIR}/RoomPlanSimple.xcarchive"
DATE_STAMP=$(date +"%Y%m%d_%H%M%S")
ARCHIVE_PATH_DATED="${BUILD_DIR}/RoomPlanSimple_${DATE_STAMP}.xcarchive"

echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
echo -e "${BLUE}  RoomPlan App - Archive Build Script${NC}"
echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "${GREEN}Configuration:${NC} ${CONFIGURATION}"
echo -e "${GREEN}Scheme:${NC} ${SCHEME}"
echo -e "${GREEN}Project Directory:${NC} ${PROJECT_DIR}"
echo -e "${GREEN}Build Directory:${NC} ${BUILD_DIR}"
echo ""

# Validate configuration
if [[ "${CONFIGURATION}" != "Debug" && "${CONFIGURATION}" != "Release" ]]; then
    echo -e "${RED}Error: Configuration must be 'Debug' or 'Release'${NC}"
    echo "Usage: $0 [Debug|Release]"
    exit 1
fi

# Create build directory if it doesn't exist
if [ ! -d "${BUILD_DIR}" ]; then
    echo -e "${YELLOW}Creating build directory...${NC}"
    mkdir -p "${BUILD_DIR}"
fi

# Always resolve the project from the script location.
cd "${PROJECT_DIR}"

# Clean build folder
echo -e "${YELLOW}Cleaning build folder...${NC}"
xcodebuild clean \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    -quiet

# Build archive
echo ""
echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
echo -e "${BLUE}  Building Archive...${NC}"
echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
echo ""

archive_args=(
    archive -scheme "${SCHEME}" -configuration "${CONFIGURATION}"
    -archivePath "${ARCHIVE_PATH_DATED}" -destination "generic/platform=iOS"
    -allowProvisioningUpdates
)
if command -v xcbeautify >/dev/null 2>&1; then
    xcodebuild "${archive_args[@]}" | xcbeautify
else
    xcodebuild "${archive_args[@]}"
fi

# Check if archive was created successfully
if [ ! -d "${ARCHIVE_PATH_DATED}/Products/Applications/RoomPlanSimple.app" ]; then
    echo ""
    echo -e "${RED}════════════════════════════════════════════════════════${NC}"
    echo -e "${RED}  Archive Build Failed!${NC}"
    echo -e "${RED}════════════════════════════════════════════════════════${NC}"
    exit 1
fi

# Create/update symlink to latest archive
if [[ -e "${ARCHIVE_PATH}" && ! -L "${ARCHIVE_PATH}" ]]; then
    echo "Refusing to replace an existing non-symlink: ${ARCHIVE_PATH}" >&2
    exit 1
fi
ln -sfn "$(basename "${ARCHIVE_PATH_DATED}")" "${ARCHIVE_PATH}"

# Only rotate timestamped archives created by this script after a successful build.
shopt -s nullglob
archives=()
for candidate in "${BUILD_DIR}"/RoomPlanSimple_*.xcarchive; do
    if [[ -d "$candidate" && ! -L "$candidate" && "${candidate##*/}" =~ ^RoomPlanSimple_[0-9]{8}_[0-9]{6}\.xcarchive$ ]]; then
        archives+=("$candidate")
    fi
done
for ((index=0; index<${#archives[@]}-5; index++)); do
    if [[ "${archives[index]}" != "${ARCHIVE_PATH_DATED}" ]]; then
        rm -rf -- "${archives[index]}"
    fi
done

# Get archive info
ARCHIVE_SIZE=$(du -sh "${ARCHIVE_PATH_DATED}" | cut -f1)
APP_PATH="${ARCHIVE_PATH_DATED}/Products/Applications/RoomPlanSimple.app"

# Extract version info if available
if [ -f "${APP_PATH}/Info.plist" ]; then
    VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${APP_PATH}/Info.plist" 2>/dev/null || echo "Unknown")
    BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "${APP_PATH}/Info.plist" 2>/dev/null || echo "Unknown")
else
    VERSION="Unknown"
    BUILD="Unknown"
fi

# Success message
echo ""
echo -e "${GREEN}════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}  Archive Build Succeeded!${NC}"
echo -e "${GREEN}════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "${GREEN}Archive Information:${NC}"
echo -e "  Location: ${ARCHIVE_PATH_DATED}"
echo -e "  Size: ${ARCHIVE_SIZE}"
echo -e "  Version: ${VERSION}"
echo -e "  Build: ${BUILD}"
echo -e "  Configuration: ${CONFIGURATION}"
echo ""
echo -e "${GREEN}Symlink:${NC} ${ARCHIVE_PATH} → $(basename "${ARCHIVE_PATH_DATED}")"
echo ""

# Next steps
echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
echo -e "${BLUE}  Next Steps${NC}"
echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "${YELLOW}To export IPA for distribution:${NC}"
echo ""
echo -e "  1. Open Xcode Organizer:"
echo -e "     ${BLUE}Xcode → Window → Organizer${NC}"
echo ""
echo -e "  2. Select the archive:"
echo -e "     ${BLUE}${ARCHIVE_PATH_DATED}${NC}"
echo ""
echo -e "  3. Click 'Distribute App' and choose:"
echo -e "     - ${GREEN}App Store Connect${NC} (for TestFlight/App Store)"
echo -e "     - ${GREEN}Ad Hoc${NC} (for testing on registered devices)"
echo -e "     - ${GREEN}Enterprise${NC} (if you have enterprise account)"
echo -e "     - ${GREEN}Development${NC} (for debugging)"
echo ""
echo -e "${GREEN}Available archives in build directory:${NC}"
du -sh "${BUILD_DIR}"/RoomPlanSimple_*.xcarchive
