import os
import ssl
import asyncio
import logging
import socket

import aiohttp
from aiohttp import web
from aiohttp.client_proto import ResponseHandler
from python_socks.async_.asyncio import Proxy
from multidict import CIMultiDict
from yarl import URL

# EliCloud Gateway configuration

ORIGIN_IP = os.getenv("ORIGIN_IP", "100.113.65.104")
ORIGIN_HOST = os.getenv("ORIGIN_HOST", "elicohen.dynv6.net")
PUBLIC_HOST = os.getenv(
    "PUBLIC_HOST", "cloud.elicohen.dynv6.net"
)

SOCKS_PROXY = os.getenv(
    "SOCKS5_PROXY", "socks5://127.0.0.1:1055"
)

PORT = int(os.getenv("PORT", "8080"))

logging.basicConfig(
    level=logging.INFO,
    format="[EliCloud] %(levelname)s: %(message)s"
)

logger = logging.getLogger("elicloud")

TLS_CONTEXT = ssl.create_default_context()
TLS_CONTEXT.minimum_version = ssl.TLSVersion.TLSv1_2

HOP_HEADERS = {
    "connection",
    "keep-alive",
    "proxy-authenticate",
    "proxy-authorization",
    "proxy-connection",
    "te",
    "trailer",
    "transfer-encoding",
    "upgrade",
}

FORWARDED_HEADERS = {
    "forwarded",
    "x-forwarded-for",
    "x-forwarded-host",
    "x-forwarded-proto",
    "x-forwarded-port",
    "x-real-ip",
}


# Secure SOCKS5 connector with explicit TLS hostname

class EliCloudConnector(aiohttp.TCPConnector):

    async def _wrap_create_connection(
        self,
        *args,
        addr_infos,
        req,
        timeout,
        client_error=aiohttp.ClientConnectorError,
        **kwargs
    ):

        sock = None

        try:
            proxy = Proxy.from_url(SOCKS_PROXY)

            sock = await proxy.connect(
                dest_host=ORIGIN_IP,
                dest_port=443,
                timeout=timeout.sock_connect or 30
            )

            loop = asyncio.get_running_loop()

            transport, protocol = await asyncio.wait_for(
                loop.create_connection(
                    self._factory,
                    sock=sock,
                    ssl=TLS_CONTEXT,
                    server_hostname=ORIGIN_HOST,
                    ssl_handshake_timeout=30
                ),
                timeout=35
            )

            sock = None

            return transport, protocol

        except Exception as error:

            if sock is not None:
                sock.close()

            logger.error(
                "Secure origin connection failed: %s: %s",
                type(error).__name__,
                str(error)
            )

            raise aiohttp.ClientConnectionError(
                str(error)
            ) from error

        except BaseException:
            if sock is not None:
                sock.close()
            raise


def filter_headers(headers, extra=None):

    blocked = set(HOP_HEADERS)

    if extra:
        blocked.update(extra)

    for value in headers.getall("Connection", []):
        blocked.update(
            item.strip().lower()
            for item in value.split(",")
        )

    return CIMultiDict(
        (key, value)
        for key, value in headers.items()
        if key.lower() not in blocked
    )


async def health(request):

    return web.json_response({
        "service": "EliCloud Gateway",
        "status": "running"
    })


async def origin_health(request):

    try:
        async with request.app["session"].get(
            f"https://{ORIGIN_IP}/status.php",
            headers={"Host": PUBLIC_HOST},
            allow_redirects=False
        ) as upstream:

            result = await upstream.json(
                content_type=None
            )

            healthy = (
                upstream.status == 200
                and result.get("installed") is True
                and result.get("maintenance") is False
                and result.get("needsDbUpgrade") is False
            )

            return web.json_response({
                "gateway": "running",
                "origin": (
                    "reachable" if healthy else "unhealthy"
                ),
                "tls_verified": True,
                "http_status": upstream.status
            }, status=200 if healthy else 503)

    except Exception as error:

        logger.warning(
            "Origin health check failed: %s: %s",
            type(error).__name__,
            str(error)
        )

        return web.json_response({
            "gateway": "running",
            "origin": "unreachable"
        }, status=502)


async def reverse_proxy(request):

    if request.host.split(":")[0].lower() != PUBLIC_HOST.lower():
        return web.Response(
            status=400,
            text="Invalid gateway hostname"
        )

    if request.method == "CONNECT":
        return web.Response(status=405)

    if request.headers.get("Upgrade"):
        return web.Response(
            status=501,
            text="Protocol upgrade not supported"
        )

    if not request.raw_path.startswith("/"):
        return web.Response(status=400)

    target = URL(
        f"https://{ORIGIN_IP}{request.raw_path}",
        encoded=True
    )

    headers = filter_headers(
        request.headers,
        FORWARDED_HEADERS | {"host", "content-length"}
    )

    headers["Host"] = PUBLIC_HOST
    headers["X-Forwarded-Host"] = PUBLIC_HOST
    headers["X-Forwarded-Proto"] = "https"
    headers["X-Forwarded-Port"] = "443"

    body = None

    if request.can_read_body:

        body = request.content.iter_chunked(65536)

        if request.content_length is not None:

            headers["Content-Length"] = str(
                request.content_length
            )

    response = None

    try:

        async with request.app["session"].request(
            method=request.method,
            url=target,
            headers=headers,
            data=body,
            allow_redirects=False,
            ssl=TLS_CONTEXT,
            server_hostname=ORIGIN_HOST
        ) as upstream:

            response_headers = filter_headers(
                upstream.headers
            )

            response = web.StreamResponse(
                status=upstream.status,
                headers=response_headers
            )

            await response.prepare(request)

            async for chunk in upstream.content.iter_chunked(
                65536
            ):
                await response.write(chunk)

            await response.write_eof()

            return response

    except (
        aiohttp.ClientError,
        asyncio.TimeoutError,
        OSError
    ) as error:

        logger.warning(
            "Upstream request failed: %s: %s",
            type(error).__name__,
            str(error)
        )

        if response is not None and response.prepared:

            if request.transport:
                request.transport.close()

            return response

        return web.Response(
            status=502,
            text=(
                "EliCloud Gateway\n"
                "The Nextcloud server is temporarily "
                "unreachable.\n"
            )
        )


async def startup(app):

    connector = EliCloudConnector(
        limit=20,
        limit_per_host=10,
        family=socket.AF_INET,
        ssl=TLS_CONTEXT
    )

    timeout = aiohttp.ClientTimeout(
        total=None,
        connect=40,
        sock_connect=30,
        sock_read=300
    )

    app["session"] = aiohttp.ClientSession(
        connector=connector,
        timeout=timeout,
        auto_decompress=False,
        cookie_jar=aiohttp.DummyCookieJar(),
        trust_env=False
    )

    logger.info("Secure reverse proxy initialized")
    logger.info("Public hostname: %s", PUBLIC_HOST)
    logger.info("Origin IP: %s", ORIGIN_IP)
    logger.info("Origin TLS hostname: %s", ORIGIN_HOST)
    logger.info("TLS certificate verification: enabled")
    logger.info("aiohttp version: %s", aiohttp.__version__)


async def shutdown(app):
    await app["session"].close()


app = web.Application(
    client_max_size=0,
    handler_args={"auto_decompress": False}
)

app.on_startup.append(startup)
app.on_cleanup.append(shutdown)

app.router.add_get("/_gateway/health", health)
app.router.add_get("/_gateway/origin", origin_health)
app.router.add_route("*", "/{path:.*}", reverse_proxy)


if __name__ == "__main__":

    logger.info("Listening on port %s", PORT)

    web.run_app(
        app,
        host="0.0.0.0",
        port=PORT,
        access_log=None
    )
