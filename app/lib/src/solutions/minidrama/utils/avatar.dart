// number of local avatars
const AVATAR_NUMBER = 20;
// get avatar asset path; any stable key (user id, name) maps to one avatar
String getAvatarUrl(String key) {
  final avatarId = key.codeUnits.fold<int>(0, (sum, c) => sum + c) % AVATAR_NUMBER;
  final avatarIdStr = avatarId.toString().padLeft(2, '0');
  return 'assets/minidrama/avatars/avatar$avatarIdStr.png';
}
