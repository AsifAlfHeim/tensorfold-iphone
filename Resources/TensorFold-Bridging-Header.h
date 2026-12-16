#include <TargetConditionals.h>
#if TARGET_OS_SIMULATOR
#include "../Sources/Engine/Simulator/tfqwen4_simulator.h"
#else
#include "tfqwen4.h"
#endif
