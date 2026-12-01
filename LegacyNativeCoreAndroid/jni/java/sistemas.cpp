#include "main.h"
#include "game/game.h"
#include "net/netgame.h"
#include "jniutil.h"

extern CGame *pGame;
extern UI *pUI;
extern CNetGame *pNetGame;

bool bNeedEnterVehicle = false;
bool OpenButton = false;
extern bool Mchat;

extern "C" {
	JNIEXPORT void JNICALL Java_com_mrp_launch_main_ui_RadialMenu_sendCommand(JNIEnv* pEnv, jobject thiz, jbyteArray str)
	{
		jboolean isCopy = true;

		jbyte* pMsg = pEnv->GetByteArrayElements(str, &isCopy);
		jsize length = pEnv->GetArrayLength(str);

		std::string szStr((char*)pMsg, length);

		if(pNetGame) {
			pNetGame->SendChatCommand((char*)szStr.c_str());
		}

		pEnv->ReleaseByteArrayElements(str, pMsg, JNI_ABORT);
	}
}

extern "C" {
	JNIEXPORT void JNICALL Java_com_mrp_launch_main_SAMP_sendCommandV(JNIEnv* pEnv, jobject thiz, jbyteArray str)
	{
		jboolean isCopy = true;

		jbyte* pMsg = pEnv->GetByteArrayElements(str, &isCopy);
		jsize length = pEnv->GetArrayLength(str);

		std::string szStr((char*)pMsg, length);

		if(pNetGame) {
			pNetGame->SendChatCommand((char*)szStr.c_str());
		}

		pEnv->ReleaseByteArrayElements(str, pMsg, JNI_ABORT);
	}
}
extern "C"
{
	JNIEXPORT void JNICALL
	Java_com_mrp_launch_main_SAMP_ClickEnterPassengerButton(JNIEnv *env, jobject thiz) 
	{
		bNeedEnterVehicle = true;
	}
}
extern "C"
{
	JNIEXPORT void JNICALL
	Java_com_mrp_launch_main_SAMP_ClickLockVehicleButton(JNIEnv *env, jobject thiz) 
	{
		pNetGame->SendChatCommand("/trancar");
	}
}


static void MaresiaSetVirtualPadKey(jint action, bool pressed)
{
	switch(action)
	{
		case 1: LocalPlayerKeys.bKeys[ePadKeys::KEY_YES] = pressed; break;
		case 2: LocalPlayerKeys.bKeys[ePadKeys::KEY_SECONDARY_ATTACK] = pressed; break;
		case 3: LocalPlayerKeys.bKeys[ePadKeys::KEY_ACTION] = pressed; break;
		case 4: LocalPlayerKeys.bKeys[ePadKeys::KEY_CROUCH] = pressed; break;
		case 5: LocalPlayerKeys.bKeys[ePadKeys::KEY_WALK] = pressed; break;
		case 6: LocalPlayerKeys.bKeys[ePadKeys::KEY_CTRL_BACK] = pressed; break;
		case 7: LocalPlayerKeys.bKeys[ePadKeys::KEY_NO] = pressed; break;
	}
}

static void MaresiaSendVirtualPadKey(jint action)
{
	MaresiaSetVirtualPadKey(action, true);
}

static void MaresiaReleaseVirtualPadKey(jint action)
{
	MaresiaSetVirtualPadKey(action, false);
}

extern "C" {
	JNIEXPORT void JNICALL Java_com_mrp_launch_main_SAMP_onClickButton(JNIEnv* pEnv, jobject thiz, jint action)
	{
		MaresiaSendVirtualPadKey(action);
	}

	JNIEXPORT void JNICALL Java_com_xyron_game_main_SAMP_onClickButton(JNIEnv* pEnv, jobject thiz, jint action)
	{
		MaresiaSendVirtualPadKey(action);
	}

	JNIEXPORT void JNICALL Java_com_mrp_launch_main_SAMP_onReleaseButton(JNIEnv* pEnv, jobject thiz, jint action)
	{
		MaresiaReleaseVirtualPadKey(action);
	}

	JNIEXPORT void JNICALL Java_com_xyron_game_main_SAMP_onReleaseButton(JNIEnv* pEnv, jobject thiz, jint action)
	{
		MaresiaReleaseVirtualPadKey(action);
	}
}

extern "C"
{
	JNIEXPORT void JNICALL
	Java_com_mrp_launch_main_SAMP_MostrarChat(JNIEnv *env, jobject thiz) 
	{
		if (Mchat == false) {
			if (pUI) { pUI->chat()->setVisible(true); Mchat = true; }
		}
		else {
			if (pUI) { pUI->chat()->setVisible(false); Mchat = false; }
		} 
	}
}

/*
		if (Tab == 0) {
			if (pUI) { pUI->playertablist()->show(); Tab = 1; }
		}
		else {
			Tab = 0;
		} 
*/