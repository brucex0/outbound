package com.plainstride.outbound.core.model
import kotlinx.serialization.Serializable
@Serializable data class RoutePlanningQuality(
    val policyVersion:String, val algorithmVersion:String, val dataVersion:String?=null,
    val coverage:String, val coverageFraction:Double, val confidence:String,
    val mappedCrossings:Int?=null, val signalCrossings:Int?=null, val pathFraction:Double?=null,
    val roadFraction:Double?=null, val trailRouterGreenScore:Double?=null, val surfaceEvidence:String?=null, val restricted:Boolean?=null,
    val trailRouterRecommendationRank:Int?=null,
    val namedRunPathFraction:Double?=null,
) {
    fun mergingAssessment(other:RoutePlanningQuality)=other.copy(
        pathFraction=if(other.coverage=="complete")other.pathFraction else pathFraction,
        roadFraction=if(other.coverage=="complete")other.roadFraction else roadFraction,
        surfaceEvidence=if(other.coverage=="complete")other.surfaceEvidence else surfaceEvidence,
        trailRouterGreenScore=trailRouterGreenScore,
        trailRouterRecommendationRank=trailRouterRecommendationRank,
        namedRunPathFraction=namedRunPathFraction,
        restricted=if(restricted==true||other.restricted==true)true else null,
    )
}
@Serializable data class RoutePlanningProvenance(
    val provider:String, val trailId:String?=null, val trailName:String?=null, val trailURL:String?=null,
    val attribution:String, val canonical:Boolean,
)
