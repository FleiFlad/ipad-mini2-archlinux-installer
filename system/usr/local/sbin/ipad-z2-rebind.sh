#!/bin/sh
if [ ! -e /sys/bus/spi/devices/spi0.0/driver ] && [ -w /sys/bus/spi/drivers/apple-z2/bind ]; then
  echo spi0.0 > /sys/bus/spi/drivers/apple-z2/bind
fi
