"""Demo external client. A user must approve every tag proposal in EveryoneNAS."""
import getpass
import json
import re
import sys
import urllib.request


class LocalOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        raise RuntimeError("不接受重定向")


def main():
    config = json.loads(getpass.getpass("粘贴临时凭据，输入内容不会显示 > "))
    base = config["endpoint"]
    if not re.fullmatch(r"http://127\.0\.0\.1:[0-9]{1,5}/v1", base):
        raise ValueError("插件只连接本机")
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), LocalOnly())

    def call(path, payload=None):
        body = json.dumps(payload).encode() if payload else None
        req = urllib.request.Request(base + path, data=body, headers={
            "Content-Type": "application/json",
            "Authorization": "Bearer " + config["token"],
        })
        with opener.open(req, timeout=5) as reply:
            return json.load(reply)

    catalog = call("/catalog")
    if catalog["plugin"] != "example.tag-by-type" or catalog["api"] != 1:
        raise ValueError("请选择与本示例匹配的清单")
    for item in catalog["files"]:
        call("/tags/" + str(item["id"]), {"tags": item["category"]})
        print("待确认", item["name"])


if __name__ == "__main__":
    try:
        main()
    except (OSError, KeyError, ValueError, RuntimeError) as err:
        sys.exit("请求失败，请检查插件授权或清单。 " + type(err).__name__)
