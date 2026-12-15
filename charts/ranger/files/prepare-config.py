#!/usr/bin/env python3
# Licensed to the Apache Software Foundation (ASF) under one or more
# contributor license agreements.  See the NOTICE file distributed with
# this work for additional information regarding copyright ownership.
# The ASF licenses this file to You under the Apache License, Version 2.0
# (the "License"); you may not use this file except in compliance with
# the License.  You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# Builds what a Ranger component's image reads at start (ranger-entrypoint.sh), in the prepare-config init container:
#
#   <out>/install.properties        the install.properties packaged in the image, with the chart's settings
#                                   (<chart>/<component>.install.properties) set in it
#   <out>/conf-overrides/<f>.properties  from <chart>/<component>--<f>.properties (XML properties, see the image)
#
# ${NAME} in a setting is replaced by the environment variable NAME (passwords come from Secrets that way, never
# from the ConfigMap). A setting keeps the style of the packaged file: "key=value" (Admin, KMS) or "key = value"
# (UserSync, TagSync), since their setup scripts read it differently.
#
#   prepare-config.py <component> <packaged install.properties> <chart dir> <out dir>
import os
import re
import sys

REF = re.compile(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}")


def expand(value, where):
    def repl(m):
        name = m.group(1)
        if name not in os.environ:
            sys.exit("prepare-config: %s refers to ${%s}, which is not set" % (where, name))
        return os.environ[name]
    return REF.sub(repl, value)


def read_settings(path):
    settings = []
    if not os.path.isfile(path):
        return settings
    with open(path, encoding="utf-8") as f:
        for raw in f:
            line = raw.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            settings.append((key.strip(), value.strip()))
    return settings


def apply(packaged, settings):
    lines = open(packaged, encoding="utf-8").read().split("\n")
    index = {}
    for i, line in enumerate(lines):
        m = re.match(r"^\s*([A-Za-z0-9_.\-]+)(\s*)=(\s*)(.*)$", line)
        if m and not line.lstrip().startswith("#"):
            index[m.group(1)] = (i, m.group(2), m.group(3))
    for key, value in settings:
        value = expand(value, key)
        if key in index:
            i, before, after = index[key]
            lines[i] = "%s%s=%s%s" % (key, before, after, value)
        else:
            lines.append("%s=%s" % (key, value))
            index[key] = (len(lines) - 1, "", "")
    return "\n".join(lines)


def main(component, packaged, chart_dir, out_dir):
    os.makedirs(os.path.join(out_dir, "conf-overrides"), exist_ok=True)
    settings = read_settings(os.path.join(chart_dir, component + ".install.properties"))
    with open(os.path.join(out_dir, "install.properties"), "w", encoding="utf-8") as f:
        f.write(apply(packaged, settings))
    print("[prepare-config] %s: install.properties with %d settings" % (component, len(settings)))
    prefix = component + "--"
    for name in sorted(os.listdir(chart_dir)):
        if name.startswith(prefix) and name.endswith(".xml.properties"):
            target = os.path.join(out_dir, "conf-overrides", name[len(prefix):])
            with open(os.path.join(chart_dir, name), encoding="utf-8") as src, open(target, "w", encoding="utf-8") as dst:
                for line in src:
                    dst.write(expand(line, name))
            print("[prepare-config] %s: %s" % (component, os.path.basename(target)))
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:5]))
