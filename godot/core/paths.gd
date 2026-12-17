# core/paths.gd — 실제 구현(SCAFFOLD 작성). 모든 담당의 테스트가 의존하므로 동작을 바꾸지 말 것.
class_name PBPaths
extends RefCounted
## 저장 위치의 뿌리. 환경변수 PB_DATA_DIR가 있으면 그 폴더(절대 경로), 없으면 user://.
## 매 호출마다 환경변수를 다시 읽는다(캐시하지 않음) → 테스트가 OS.set_environment로 바꾸면 즉시 반영된다.
## 스레드에서 불러도 안전하다.

const ENV_VAR := "PB_DATA_DIR"


## 끝에 '/'가 붙은 저장 폴더 경로. PB_DATA_DIR 폴더가 없으면 만든다.
static func root() -> String:
	var dir: String = OS.get_environment(ENV_VAR).strip_edges()
	if dir.is_empty():
		return "user://"
	dir = dir.replace("\\", "/")
	if not dir.ends_with("/"):
		dir += "/"
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	return dir
