/* SPDX-License-Identifier: GPL-2.0 */
/*
 * Package version as module info, force-included by the Kbuild file. Defined
 * without includes so it cannot change the driver's own include order.
 */
static const char applesmc_t2_pkg_version[]
	__attribute__((__used__, __section__(".modinfo"), __aligned__(1))) =
	"version=" APPLESMC_T2_VERSION;
