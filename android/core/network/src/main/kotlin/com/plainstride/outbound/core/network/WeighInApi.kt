package com.plainstride.outbound.core.network

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.ResponseBody
import retrofit2.Response
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory
import retrofit2.http.Body
import retrofit2.http.DELETE
import retrofit2.http.GET
import retrofit2.http.Header
import retrofit2.http.PATCH
import retrofit2.http.POST
import retrofit2.http.Path
import retrofit2.http.Query
import retrofit2.http.Streaming

@Serializable
data class WeighInDto(
    val id: String,
    val measuredOn: String,
    val weightGrams: Int,
    val revision: Int,
    val hasPhoto: Boolean,
)

@Serializable
data class WeighInPageDto(val entries: List<WeighInDto>, val nextBefore: String?)

@Serializable
data class MeasurementPhotoUpload(val clientPhotoId: String, val purpose: String, val base64: String)

@Serializable
data class MeasurementPhotoResponse(val photoId: String)

interface WeighInApi {
    @GET("v1/weigh-ins")
    suspend fun list(
        @Header("Authorization") authorization: String,
        @Query("before") before: String? = null,
        @Query("from") from: String? = null,
        @Query("to") to: String? = null,
        @Query("limit") limit: Int? = null,
    ): Response<WeighInPageDto>

    @GET("v1/weigh-ins/{id}")
    suspend fun entry(
        @Header("Authorization") authorization: String,
        @Path("id") id: String,
    ): Response<WeighInDto>

    @POST("v1/weigh-ins")
    suspend fun create(
        @Header("Authorization") authorization: String,
        @Body body: JsonObject,
    ): Response<WeighInDto>

    @PATCH("v1/weigh-ins/{id}")
    suspend fun update(
        @Header("Authorization") authorization: String,
        @Path("id") id: String,
        @Header("If-Match") revision: String,
        @Body body: JsonObject,
    ): Response<WeighInDto>

    @DELETE("v1/weigh-ins/{id}")
    suspend fun delete(
        @Header("Authorization") authorization: String,
        @Path("id") id: String,
        @Header("If-Match") revision: String,
    ): Response<Unit>

    @Streaming
    @GET("v1/weigh-ins/{id}/photo")
    suspend fun photo(
        @Header("Authorization") authorization: String,
        @Path("id") id: String,
    ): Response<ResponseBody>

    @POST("v1/media/measurement-photos")
    suspend fun upload(
        @Header("Authorization") authorization: String,
        @Body body: MeasurementPhotoUpload,
    ): Response<MeasurementPhotoResponse>
}

fun createWeighInApi(baseUrl: String, client: OkHttpClient): WeighInApi = Retrofit.Builder()
    .baseUrl(if (baseUrl.endsWith('/')) baseUrl else "$baseUrl/")
    .client(client)
    .addConverterFactory(PlainstrideJson.asConverterFactory("application/json".toMediaType()))
    .build()
    .create(WeighInApi::class.java)
