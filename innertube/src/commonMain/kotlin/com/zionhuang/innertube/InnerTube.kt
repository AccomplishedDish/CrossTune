package com.zionhuang.innertube

import com.zionhuang.innertube.models.Context
import com.zionhuang.innertube.models.YouTubeClient
import com.zionhuang.innertube.models.YouTubeLocale
import com.zionhuang.innertube.models.body.*
import com.zionhuang.innertube.utils.parseCookieString
import com.zionhuang.innertube.utils.sha1
import io.ktor.client.*
import io.ktor.client.engine.HttpClientEngine
import io.ktor.client.engine.ProxyConfig
import io.ktor.client.plugins.*
import io.ktor.client.plugins.compression.*
import io.ktor.client.plugins.contentnegotiation.*
import io.ktor.client.request.*
import io.ktor.http.*
import io.ktor.serialization.kotlinx.json.*
import io.ktor.util.collections.ConcurrentMap
import io.ktor.util.date.getTimeMillis
import io.ktor.util.encodeBase64
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.json.Json

/**
 * Provide access to InnerTube endpoints.
 * For making HTTP requests, not parsing response.
 */
class InnerTube {
    private var httpClient = createClient()

    // CrossTune : la langue du système, lue par la plateforme (InnerTube.jvm.kt, InnerTube.ios.kt).
    var locale = systemLocale()
    var visitorData: String? = null
    var dataSyncId: String? = null
    var cookie: String? = null
        set(value) {
            field = value
            cookieMap = if (value == null) emptyMap() else parseCookieString(value)
        }
    private var cookieMap = emptyMap<String, String>()

    /**
     * The account a request is made on behalf of (context.user.onBehalfOfUser): [dataSyncId], but
     * only while the cookie proves a sign-in. YouTube Music's page gives a signed-out visitor a
     * DATASYNC_ID too ("V2e6a5248||"), and a request that names one with no sign-in behind it is
     * answered 401, "missing required authentication credential". Every radio start names the
     * account, so somebody who had once opened the sign-in page and left it had every radio
     * refused, while search and Home worked (Val, 4 Nov 2026).
     */
    val accountId: String?
        get() = dataSyncId?.takeIf { it.isNotBlank() && "SAPISID" in cookieMap }

    // CrossTune : ProxyConfig de Ktor, qui est java.net.Proxy sur la JVM.
    var proxy: ProxyConfig? = null
        set(value) {
            field = value
            httpClient.close()
            httpClient = createClient()
            familyClients.values.forEach { it.close() }
            familyClients.clear()
            freshClients.values.forEach { it.close() }
            freshClients.clear()
        }

    /**
     * One client per [AddressPolicy], made when first asked for.
     *
     * Separate clients rather than one with a switch: OkHttp reuses a pooled connection for any
     * request to the same host, so a client that had connected over IPv6 would go on sending over
     * IPv6 whatever it was told afterwards.
     */
    private val familyClients = ConcurrentMap<AddressPolicy, HttpClient>()

    /**
     * The client for [policy], or the ordinary one when there is none or a proxy is set. Through a
     * proxy the proxy picks the family, and pinning the lookup of its own name would only break it.
     */
    private fun clientFor(policy: AddressPolicy?): HttpClient =
        if (policy == null || proxy != null) httpClient
        else familyClients.computeIfAbsent(policy) { createClient(policy) }

    /**
     * Clients that keep no connection, one per policy, made when first asked for: a second try of
     * /player goes out on a new connection, never on the pooled one the first may be stuck on.
     * On 20 Oct 2026 a request on a connection the network had dropped never answered, and the
     * same request on a new one answered at once, every time.
     */
    private val freshClients = ConcurrentMap<Any, HttpClient>()
    private val noPolicy = Any()

    private fun freshClientFor(policy: AddressPolicy?): HttpClient {
        val effective = policy.takeIf { proxy == null }
        return freshClients.computeIfAbsent(effective ?: noPolicy) { createClient(effective, fresh = true) }
    }

    var useLoginForBrowse: Boolean = false

    /**
     * CrossTune : un moteur HTTP imposé par les tests (MockEngine, sans réseau). Le changer refait
     * les clients, comme le fait [proxy].
     */
    internal var testEngine: HttpClientEngine? = null
        set(value) {
            field = value
            proxy = proxy
        }

    /**
     * Closes every idle kept connection. A request our own deadline cut was cancelled, not timed
     * out, so OkHttp never learned that its connection was dead; on a network that dropped one
     * connection silently the others idle beside it are no better, and the next client and the
     * quiet retry took them.
     *
     * CrossTune : le pool d'OkHttp est dans InnerTube.jvm.kt ; sur iOS, rien à faire.
     */
    fun forgetIdleConnections() {
        forgetPlatformIdleConnections()
    }

    @OptIn(ExperimentalSerializationApi::class)
    // CrossTune : le moteur (OkHttp ou Darwin) et ses réglages viennent de platformHttpClient.
    private fun createClient(policy: AddressPolicy? = null, fresh: Boolean = false) = httpClientFor(testEngine, proxy, policy, fresh) {
        expectSuccess = true

        install(ContentNegotiation) {
            json(Json {
                ignoreUnknownKeys = true
                explicitNulls = false
                encodeDefaults = true
            })
        }

        install(ContentEncoding) {
            gzip(0.9F)
            deflate(0.8F)
        }

        // There was no timeout at all, so a request that never answered never failed either. A
        // refresh makes nineteen of these, and one of them hanging pinned the whole load: the
        // songs arrived, the spinner kept turning, and because the spinner is also the guard
        // against two loads at once, pulling again did nothing until the app was restarted.
        // Generous rather than snappy, because a slow connection is not a broken one.
        install(HttpTimeout) {
            connectTimeoutMillis = 15_000
            socketTimeoutMillis = 20_000
            requestTimeoutMillis = 30_000
        }

        defaultRequest {
            url(YouTubeClient.API_URL_YOUTUBE_MUSIC)
        }
    }

    private fun HttpRequestBuilder.ytClient(client: YouTubeClient, setLogin: Boolean = false) {
        contentType(ContentType.Application.Json)
        headers {
            append("X-Goog-Api-Format-Version", "1")
            append("X-YouTube-Client-Name", client.clientId /* Not a typo. The Client-Name header does contain the client id. */)
            append("X-YouTube-Client-Version", client.clientVersion)
            append("X-Origin", YouTubeClient.ORIGIN_YOUTUBE_MUSIC)
            append("Referer", YouTubeClient.REFERER_YOUTUBE_MUSIC)
            if (setLogin && client.loginSupported) {
                cookie?.let { cookie ->
                    append("cookie", cookie)
                    if ("SAPISID" !in cookieMap) return@let
                    val currentTime = getTimeMillis() / 1000
                    val sapisidHash = sha1("$currentTime ${cookieMap["SAPISID"]} ${YouTubeClient.ORIGIN_YOUTUBE_MUSIC}")
                    append("Authorization", "SAPISIDHASH ${currentTime}_${sapisidHash} SAPISID1PHASH ${currentTime}_${sapisidHash} SAPISID3PHASH ${currentTime}_${sapisidHash}")
                }
            }
        }
        userAgent(client.userAgent)
        parameter("prettyPrint", false)
    }

    suspend fun search(
        client: YouTubeClient,
        query: String? = null,
        params: String? = null,
        continuation: String? = null,
        // True asks as a visitor whatever useLoginForBrowse says. See searchRequest.
        anonymous: Boolean = false,
    ) = httpClient.post("search") {
        searchRequest(client, query, params, continuation, anonymous)
    }

    /**
     * What a search sends, apart from where it goes.
     *
     * [anonymous] leaves the account out of it even when the app browses as the account: no
     * cookie, no Authorization, and nobody the request is on behalf of. The visitor's id and the
     * locale stay, as on every request of somebody signed out. It is for the library import,
     * whose hundreds of lookups are not searches the account made.
     *
     * Apart from [search] so that what goes out can be read without a network.
     */
    fun HttpRequestBuilder.searchRequest(
        client: YouTubeClient,
        query: String?,
        params: String?,
        continuation: String?,
        anonymous: Boolean,
    ) {
        val asAccount = useLoginForBrowse && !anonymous
        ytClient(client, setLogin = asAccount)
        setBody(
            SearchBody(
                context = client.toContext(
                    locale,
                    visitorData,
                    if (asAccount) accountId else null
                ),
                query = query,
                params = params
            )
        )
        parameter("continuation", continuation)
        parameter("ctoken", continuation)
    }

    suspend fun player(
        client: YouTubeClient,
        videoId: String,
        playlistId: String?,
        signatureTimestamp: Int?,
        webPlayerPot: String?,
        // Null asks as a visitor YouTube has never seen, and the answer carries a new visitorData.
        visitorData: String? = this.visitorData,
        // Null keeps this.locale.hl. YouTube writes playabilityStatus.reason in whatever hl the
        // request carried, and the app's own hl follows the user's content language, so a refusal
        // came back in French or German with nothing in the app able to recognise it as one. The
        // callers that pass "en" are in YTPlayerUtils: resolveOnce, playerResponseForMetadata and
        // loudnessFor.
        hlOverride: String? = null,
        // Null connects the way every other call does. See AddressPolicy.
        addressPolicy: AddressPolicy? = null,
        // The request as YouTube Music's own page makes it: the Origin and the visitor's id among
        // the headers, and in the body the three fields the page sends and the app never has. For
        // the experiment's web client (YTPlayerUtils.TRIAL_CLIENT). False changes nothing.
        asWebPage: Boolean = false,
        // A second try, on a new connection: see freshClients.
        fresh: Boolean = false,
    ) = (if (fresh) freshClientFor(addressPolicy) else clientFor(addressPolicy)).post("player") {
        ytClient(client, setLogin = true)
        if (asWebPage) {
            headers {
                append("Origin", YouTubeClient.ORIGIN_YOUTUBE_MUSIC)
                visitorData?.let { append("X-Goog-Visitor-Id", it) }
            }
        }
        setBody(
            PlayerBody(
                context = client.toContext(locale, visitorData, accountId, hlOverride).let {
                    if (client.isEmbedded) {
                        it.copy(
                            thirdParty = Context.ThirdParty(
                                embedUrl = "https://www.youtube.com/watch?v=${videoId}"
                            )
                        )
                    } else it
                },
                videoId = videoId,
                playlistId = playlistId,
                playbackContext = if (client.useSignatureTimestamp && signatureTimestamp != null) {
                    PlayerBody.PlaybackContext(
                        PlayerBody.PlaybackContext.ContentPlaybackContext(
                            signatureTimestamp,
                            html5Preference = "HTML5_PREF_WANTS".takeIf { asWebPage },
                        ),
                        adPlaybackContext = PlayerBody.PlaybackContext.AdPlaybackContext().takeIf { asWebPage },
                    )
                } else null,
                serviceIntegrityDimensions = if (client.useWebPoTokens && webPlayerPot != null) {
                    PlayerBody.ServiceIntegrityDimensions(webPlayerPot)
                } else null,
                videoCheckOk = true.takeIf { asWebPage },
            )
        )
    }

    suspend fun registerPlayback(
        url: String,
        cpn: String,
        playlistId: String?,
        client: YouTubeClient = YouTubeClient.WEB_REMIX,
    ) = httpClient.get(url) {
        ytClient(client, true)
        parameter("ver", "2")
        parameter("c", client.clientName)
        parameter("cpn", cpn)

        if (playlistId != null) {
            parameter("list", playlistId)
            parameter("referrer", "https://music.youtube.com/playlist?list=$playlistId")
        }
    }

    suspend fun browse(
        client: YouTubeClient,
        browseId: String? = null,
        params: String? = null,
        continuation: String? = null,
        setLogin: Boolean = false,
    ) = httpClient.post("browse") {
        ytClient(client, setLogin = setLogin || useLoginForBrowse)
        setBody(
            BrowseBody(
                context = client.toContext(
                    locale,
                    visitorData,
                    if (setLogin || useLoginForBrowse) accountId else null
                ),
                browseId = browseId,
                params = params,
                continuation = continuation
            )
        )
    }

    suspend fun next(
        client: YouTubeClient,
        videoId: String?,
        playlistId: String?,
        playlistSetVideoId: String?,
        index: Int?,
        params: String?,
        continuation: String? = null,
    ) = httpClient.post("next") {
        nextRequest(client, videoId, playlistId, playlistSetVideoId, index, params, continuation)
    }

    /** What a next (a radio, a queue's continuation) sends, apart from where it goes, as [searchRequest]. */
    fun HttpRequestBuilder.nextRequest(
        client: YouTubeClient,
        videoId: String?,
        playlistId: String?,
        playlistSetVideoId: String?,
        index: Int?,
        params: String?,
        continuation: String? = null,
    ) {
        ytClient(client, setLogin = true)
        setBody(
            NextBody(
                context = client.toContext(locale, visitorData, accountId),
                videoId = videoId,
                playlistId = playlistId,
                playlistSetVideoId = playlistSetVideoId,
                index = index,
                params = params,
                continuation = continuation
            )
        )
    }

    suspend fun getSearchSuggestions(
        client: YouTubeClient,
        input: String,
    ) = httpClient.post("music/get_search_suggestions") {
        ytClient(client)
        setBody(
            GetSearchSuggestionsBody(
                context = client.toContext(locale, visitorData, null),
                input = input
            )
        )
    }

    suspend fun getQueue(
        client: YouTubeClient,
        videoIds: List<String>?,
        playlistId: String?,
    ) = httpClient.post("music/get_queue") {
        ytClient(client)
        setBody(
            GetQueueBody(
                context = client.toContext(locale, visitorData, null),
                videoIds = videoIds,
                playlistId = playlistId
            )
        )
    }

    suspend fun getTranscript(
        client: YouTubeClient,
        videoId: String,
    ) = httpClient.post("https://music.youtube.com/youtubei/v1/get_transcript") {
        parameter("key", "AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX3")
        headers {
            append("Content-Type", "application/json")
        }
        setBody(
            GetTranscriptBody(
                context = client.toContext(locale, null, null),
                params = "\n${11.toChar()}$videoId".encodeBase64()
            )
        )
    }

    suspend fun getSwJsData() = httpClient.get("https://music.youtube.com/sw.js_data")

    suspend fun accountMenu(client: YouTubeClient) = httpClient.post("account/account_menu") {
        ytClient(client, setLogin = true)
        setBody(AccountMenuBody(client.toContext(locale, visitorData, accountId)))
    }

    suspend fun likeVideo(
        client: YouTubeClient,
        videoId: String,
    ) = httpClient.post("like/like") {
        ytClient(client, setLogin = true)
        setBody(
            LikeBody(
                context = client.toContext(locale, visitorData, accountId),
                target = LikeBody.Target.VideoTarget(videoId)
            )
        )
    }

    suspend fun unlikeVideo(
        client: YouTubeClient,
        videoId: String,
    ) = httpClient.post("like/removelike") {
        ytClient(client, setLogin = true)
        setBody(
            LikeBody(
                context = client.toContext(locale, visitorData, accountId),
                target = LikeBody.Target.VideoTarget(videoId)
            )
        )
    }

    suspend fun subscribeChannel(
        client: YouTubeClient,
        channelId: String,
    ) = httpClient.post("subscription/subscribe") {
        ytClient(client, setLogin = true)
        setBody(
            SubscribeBody(
                context = client.toContext(locale, visitorData, accountId),
                channelIds = listOf(channelId)
            )
        )
    }

    suspend fun unsubscribeChannel(
        client: YouTubeClient,
        channelId: String,
    ) = httpClient.post("subscription/unsubscribe") {
        ytClient(client, setLogin = true)
        setBody(
            SubscribeBody(
                context = client.toContext(locale, visitorData, accountId),
                channelIds = listOf(channelId)
            )
        )
    }

    suspend fun likePlaylist(
        client: YouTubeClient,
        playlistId: String,
    ) = httpClient.post("like/like") {
        ytClient(client, setLogin = true)
        setBody(
            LikeBody(
                context = client.toContext(locale, visitorData, accountId),
                target = LikeBody.Target.PlaylistTarget(playlistId)
            )
        )
    }

    suspend fun unlikePlaylist(
        client: YouTubeClient,
        playlistId: String,
    ) = httpClient.post("like/removelike") {
        ytClient(client, setLogin = true)
        setBody(
            LikeBody(
                context = client.toContext(locale, visitorData, accountId),
                target = LikeBody.Target.PlaylistTarget(playlistId)
            )
        )
    }

    suspend fun addToPlaylist(
        client: YouTubeClient,
        playlistId: String,
        videoId: String,
    ) = httpClient.post("browse/edit_playlist") {
        ytClient(client, setLogin = true)
        setBody(
            EditPlaylistBody(
                context = client.toContext(locale, visitorData, accountId),
                playlistId = playlistId.removePrefix("VL"),
                actions = listOf(
                    Action.AddVideoAction(addedVideoId = videoId)
                )
            )
        )
    }

    suspend fun addPlaylistToPlaylist(
        client: YouTubeClient,
        playlistId: String,
        addPlaylistId: String,
    ) = httpClient.post("browse/edit_playlist") {
        ytClient(client, setLogin = true)
        setBody(
            EditPlaylistBody(
                context = client.toContext(locale, visitorData, accountId),
                playlistId = playlistId.removePrefix("VL"),
                actions = listOf(
                    Action.AddPlaylistAction(addedFullListId = addPlaylistId)
                )
            )
        )
    }

    suspend fun removeFromPlaylist(
        client: YouTubeClient,
        playlistId: String,
        videoId: String,
        setVideoId: String,
    ) = httpClient.post("browse/edit_playlist") {
        ytClient(client, setLogin = true)
        setBody(
            EditPlaylistBody(
                context = client.toContext(locale, visitorData, accountId),
                playlistId = playlistId.removePrefix("VL"),
                actions = listOf(
                    Action.RemoveVideoAction(
                        removedVideoId = videoId,
                        setVideoId = setVideoId,
                    )
                )
            )
        )
    }

    suspend fun moveSongPlaylist(
        client: YouTubeClient,
        playlistId: String,
        setVideoId: String,
        successorSetVideoId: String,
    ) = httpClient.post("browse/edit_playlist") {
        ytClient(client, setLogin = true)
        setBody(
            EditPlaylistBody(
                context = client.toContext(locale, visitorData, accountId),
                playlistId = playlistId,
                actions = listOf(
                    Action.MoveVideoAction(
                        movedSetVideoIdSuccessor = successorSetVideoId,
                        setVideoId = setVideoId,
                    )
                )

            )
        )
    }

    suspend fun createPlaylist(
        client: YouTubeClient,
        title: String,
    ) = httpClient.post("playlist/create") {
        ytClient(client, true)
        setBody(
            CreatePlaylistBody(
                context = client.toContext(locale, visitorData, accountId),
                title = title
            )
        )
    }

    suspend fun renamePlaylist(
        client: YouTubeClient,
        playlistId: String,
        name: String,
    ) = httpClient.post("browse/edit_playlist") {
        ytClient(client, setLogin = true)
        setBody(
            EditPlaylistBody(
                context = client.toContext(locale, visitorData, accountId),
                playlistId = playlistId,
                actions = listOf(
                    Action.RenamePlaylistAction(
                        playlistName = name
                    )
                )
            )
        )
    }

    suspend fun deletePlaylist(
        client: YouTubeClient,
        playlistId: String,
    ) = httpClient.post("playlist/delete") {
        ytClient(client, setLogin = true)
        setBody(
            PlaylistDeleteBody(
                context = client.toContext(locale, visitorData, accountId),
                playlistId = playlistId
            )
        )
    }
}
