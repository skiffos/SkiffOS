################################################################################
#
# skiff-core
#
################################################################################

SKIFF_CORE_VERSION = 78a434b8f63437693a0a64bd31730b7df9c36b7e
SKIFF_CORE_SITE = $(call github,skiffos,skiff-core,$(SKIFF_CORE_VERSION))
SKIFF_CORE_LICENSE = MIT
SKIFF_CORE_LICENSE_FILES = LICENSE

SKIFF_CORE_BUILD_TARGETS = cmd/skiff-core

SKIFF_CORE_TAGS = cgo static_build
SKIFF_CORE_LDFLAGS = \
	-X main.gitCommit="$(SKIFF_CORE_VERSION)"

$(eval $(golang-package))
